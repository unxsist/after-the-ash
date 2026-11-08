"""The premium props pilot: the pottery set (`jar`, `pot_tall`, `pots_a`) and the `basket`, all on one 2048 atlas page (`pa_pottery`: albedo, normal, ORM): one material, one surface per piece.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\village\\pa_pottery.py -- [--fast] [--no-install] [--only=jar,pot_tall,pots_a,basket] [--out=build/props/pottery] [--sheets]

Workflow (the working notes):
  1 brief        each Pot below says its story and size. Concepts: art/inbox/props_05_amphora_turn, foundation_turnaround_test (jar), props_08_basket_turn, village_v2_props.png.
  2 plan         plan_of() makes the report's part plan from the spec.
  3 generator    build_pot(spec, high=False) is the same code for the game mesh and the bake source: same wobble, chips and handle paths, only denser, so they agree without a cage.
  4 report       report.check on the separate parts.
  7 surface      the lathe's metre UVs stay as a layer ("met"): paint strips go through them, so the bands are undistorted around and along the profile whatever the atlas UVs do.
                 High poly: voxel union of body and handles, handle roots smoothed into real fillets, throwing rings, grog, the glaze's raised edge and drips, slip paint standing a hair proud.
  9 engine       one kit piece per asset on the slot pa_pottery (village_kit.gd), plus a contact ring (slot pa_contact) and, on the basket, flower cards (slot pa_flowers, pa_common.py).

Only masks come from code; the colour comes from GPT images: band_spray, band_garland, band_neck, fired_clay, weave_wicker (band_leaf, band_vine stay for pots_b and pots_c). Recipe, parameters and what still falls short: the working notes
"""
import json
import math
import os
import random
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))  # art/blender: lib, veg_common
sys.path.insert(0, HERE)  # vk
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), "tools"))

import bmesh  # noqa: E402
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402
from mathutils.bvhtree import BVHTree  # noqa: E402

import lib  # noqa: E402
from lib import bake, compat, export, img, report, rig, shapes, uv  # noqa: E402
import pa_common  # noqa: E402
from site_common import Noise  # noqa: E402  (lib.sdf put sites/ on the path)

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/props/pottery"))
SLOT = "pa_pottery"
PAGE = int(ARGS.get("page", 2048))
INBOX = os.path.join(lib.ROOT, "art", "inbox")
TEX_OUT = os.path.join(lib.TEXTURES, "village")
MODELS = os.path.join(lib.ROOT, "game", "assets", "models", "village")


def S(*x):
    """sRGB 0-255 to linear."""
    return img.to_lin(np.array(x, np.float32) / 255.0)


CLAY_LIN = S(160, 98, 70)  # the fired body's colour (the concepts' bare foot); glaze and weather go on top
CREAM_LIN = S(198, 174, 136)  # palette cream: the slip
HONEY_LIN = S(196, 120, 52)  # the glaze where it runs fat: the drips, its lower edge


# ---------------------------------------------------------------- the specs: profiles read off the concepts, in metres, foot to lip, then down the throat

class Pot:
    def __init__(self, **k):
        self.__dict__.update(k)


JAR = Pot(
    # A grain jar by the door, thrown years ago, its lip broken on the door side, a hairline running down from the break. Glazed honey down to the bare foot. 0.70 m tall.
    id="jar", kind="storage_jar", height=0.70, segments=36, wobble=0.009, wobble_freq=1.2, lean=1.3, lean_dir=68.0, rim=0.0045, rim_band=0.07, sink=0.018, seed=11,
    profile=[(0.0, 0.0), (0.126, 0.0), (0.139, 0.006), (0.143, 0.036), (0.136, 0.066), (0.141, 0.083), (0.182, 0.118), (0.234, 0.172), (0.274, 0.236), (0.295, 0.3), (0.29, 0.368),
             (0.256, 0.436), (0.202, 0.49), (0.152, 0.527), (0.13, 0.552), (0.134, 0.566), (0.125, 0.579), (0.122, 0.604), (0.126, 0.632), (0.136, 0.652), (0.147, 0.668), (0.151, 0.679),
             (0.146, 0.688), (0.136, 0.69), (0.127, 0.684), (0.113, 0.664), (0.096, 0.6), (0.12, 0.48), (0.0, 0.43)],
    handles=[dict(a=4.0, z_top=0.532, z_bot=0.4, reach=0.046, w=0.062, t=0.05, k=1.0), dict(a=184.0, z_top=0.52, z_bot=0.415, reach=0.036, w=0.052, t=0.056, k=1.1)],
    chips=[dict(a=103.0, z=0.684, r=0.14, up=3.0, size=0.03), dict(a=86.0, z=0.676, r=0.154, up=0.6, size=0.012)],
    crack=None,
    glaze=dict(z=0.2, wave=0.016, drips=15, drip_len=(0.03, 0.1), drip_w=(0.011, 0.02), tint=(0.94, 0.84, 0.74), honey=0.14),
    bands=[("band_garland", 0.205, 0.455, 0.295, 3), ("band_neck", 0.468, 0.538, 0.2, 3)],
    lip=0.664,
    tint=(1.0, 1.0, 1.0),
)

AMPHORA_TALL = Pot(
    # The village's big oil amphora by the door: 1 m, the tallest thing short of a person's chest. One handle has cracked and been bound with rope. Exaggerated lip and handles for the high camera.
    id="pot_tall", kind="amphora", height=1.0, segments=36, wobble=0.008, wobble_freq=1.1, lean=1.6, lean_dir=205.0, rim=0.005, rim_band=0.08, sink=0.018, seed=23,
    profile=[(0.0, 0.0), (0.122, 0.0), (0.142, 0.008), (0.148, 0.046), (0.128, 0.086), (0.132, 0.106), (0.168, 0.16), (0.216, 0.25), (0.262, 0.355), (0.296, 0.46), (0.31, 0.56), (0.298, 0.645),
             (0.25, 0.72), (0.186, 0.772), (0.138, 0.808), (0.122, 0.83), (0.127, 0.846), (0.117, 0.86), (0.113, 0.895), (0.118, 0.93), (0.128, 0.955), (0.14, 0.973), (0.145, 0.985), (0.14, 0.995),
             (0.129, 1.0), (0.119, 0.994), (0.102, 0.965), (0.088, 0.88), (0.11, 0.74), (0.0, 0.68)],
    handles=[dict(a=8.0, z_top=0.89, z_bot=0.715, reach=0.05, w=0.078, t=0.062, k=1.0), dict(a=191.0, z_top=0.875, z_bot=0.73, reach=0.044, w=0.066, t=0.066, k=1.12)],
    chips=[dict(a=300.0, z=0.994, r=0.13, up=3.0, size=0.03), dict(a=283.0, z=0.986, r=0.146, up=0.6, size=0.012)],
    crack=None,
    rope_on=1,
    glaze=dict(z=0.25, wave=0.022, drips=19, drip_len=(0.04, 0.15), drip_w=(0.012, 0.024), tint=(0.98, 0.86, 0.7), honey=0.2),
    bands=[("band_spray", 0.235, 0.655, 0.3, 3), ("band_neck", 0.695, 0.795, 0.25, 3)],
    lip=0.97,
    tint=(0.97, 0.96, 0.95),
)

AMPHORA_MID = Pot(
    # pots_a's tall one: the same family, thinner, one handle broken clean off (its two stumps remain), so the group isn't three whole pots.
    id="pots_a_amphora", kind="storage_jar", height=0.78, segments=28, wobble=0.01, wobble_freq=1.4, lean=2.0, lean_dir=320.0, rim=0.0045, rim_band=0.06, sink=0.016, seed=31,
    profile=[(0.0, 0.0), (0.098, 0.0), (0.112, 0.006), (0.116, 0.036), (0.1, 0.066), (0.106, 0.08), (0.146, 0.135), (0.196, 0.23), (0.232, 0.33), (0.243, 0.42), (0.226, 0.5), (0.178, 0.565),
             (0.124, 0.614), (0.094, 0.645), (0.097, 0.66), (0.088, 0.672), (0.087, 0.7), (0.092, 0.722), (0.1, 0.74), (0.11, 0.753), (0.114, 0.763), (0.11, 0.773), (0.1, 0.778), (0.09, 0.772), (0.074, 0.74), (0.066, 0.66), (0.085, 0.59), (0.0, 0.54)],
    handles=[dict(a=40.0, z_top=0.695, z_bot=0.54, reach=0.044, w=0.06, t=0.048, k=1.0)],
    chips=[dict(a=150.0, z=0.772, r=0.1, up=3.0, size=0.024), dict(a=135.0, z=0.766, r=0.114, up=0.6, size=0.01)],
    crack=None,
    glaze=dict(z=0.17, wave=0.02, drips=12, drip_len=(0.03, 0.1), drip_w=(0.009, 0.017), tint=(0.92, 0.86, 0.72), honey=0.1),
    bands=[("band_spray", 0.19, 0.5, 0.24, 3), ("band_neck", 0.515, 0.6, 0.17, 3)],
    lip=0.75,
    tint=(0.94, 0.9, 0.86),
)

ROUND = Pot(
    # pots_a's round pot: a squat cooking pot, sooted a little low down from the fire. Slip band with the dark vine.
    id="pots_a_round", kind="pot", height=0.44, segments=22, wobble=0.014, wobble_freq=1.5, lean=1.8, lean_dir=110.0, rim=0.004, rim_band=0.05, sink=0.014, seed=37,
    profile=[(0.0, 0.0), (0.086, 0.0), (0.098, 0.005), (0.1, 0.026), (0.096, 0.042), (0.13, 0.075), (0.172, 0.13), (0.2, 0.2), (0.202, 0.26), (0.178, 0.32), (0.14, 0.36), (0.118, 0.38), (0.114, 0.395),
             (0.119, 0.41), (0.126, 0.422), (0.129, 0.431), (0.124, 0.438), (0.113, 0.44), (0.103, 0.432), (0.096, 0.4), (0.11, 0.33), (0.0, 0.29)],
    handles=[],
    chips=[dict(a=20.0, z=0.436, r=0.114, up=3.0, size=0.02), dict(a=33.0, z=0.43, r=0.128, up=0.6, size=0.009)],
    crack=None,
    glaze=dict(z=0.09, wave=0.012, drips=9, drip_len=(0.02, 0.05), drip_w=(0.008, 0.013), tint=(0.95, 0.85, 0.75), honey=0.08),
    bands=[("band_garland", 0.1, 0.34, 0.2, 4)],
    lip=0.416,
    tint=(1.02, 0.97, 0.92),
    soot=0.5,
)

CUP = Pot(
    # pots_a's little drinking cup: thumb-pinched, left on the ground.
    id="pots_a_cup", kind="pot_small", height=0.13, segments=18, wobble=0.035, wobble_freq=1.7, lean=3.0, lean_dir=20.0, rim=0.003, rim_band=0.02, sink=0.006, seed=41,
    profile=[(0.0, 0.0), (0.04, 0.0), (0.05, 0.006), (0.054, 0.03), (0.06, 0.08), (0.068, 0.122), (0.07, 0.132), (0.063, 0.135), (0.056, 0.126), (0.048, 0.07), (0.0, 0.025)],
    handles=[],
    chips=[],
    crack=None,
    glaze=dict(z=0.05, wave=0.006, drips=5, drip_len=(0.008, 0.016), drip_w=(0.004, 0.007), tint=(0.95, 0.85, 0.75), honey=0.08),
    bands=[("band_neck", 0.06, 0.112, 0.06, 1)],
    lip=0.112,
    tint=(1.0, 0.94, 0.88),
)

# pots_b: a lidded grain jar, a pouring jug, a bowl of windfalls (the old group's places)
STORAGE = Pot(
    id="pots_b_store", kind="storage_jar", height=0.62, segments=22, wobble=0.011, wobble_freq=1.3, lean=1.4, lean_dir=250.0, rim=0.004, rim_band=0.05, sink=0.016, seed=51,
    profile=[(0.0, 0.0), (0.11, 0.0), (0.124, 0.006), (0.128, 0.03), (0.122, 0.056), (0.15, 0.1), (0.2, 0.17), (0.236, 0.25), (0.246, 0.33), (0.232, 0.4), (0.196, 0.46), (0.156, 0.5), (0.136, 0.525), (0.133, 0.55),
             (0.142, 0.572), (0.149, 0.59), (0.145, 0.6), (0.135, 0.604), (0.124, 0.598), (0.112, 0.57), (0.11, 0.48), (0.0, 0.42)],
    handles=[dict(a=128.0, z_top=0.5, z_bot=0.42, reach=0.034, w=0.05, t=0.038, k=1.0), dict(a=309.0, z_top=0.478, z_bot=0.39, reach=0.02, w=0.038, t=0.046, k=1.26)],
    chips=[dict(a=40.0, z=0.6, r=0.14, up=3.0, size=0.02)],
    crack=None,
    lid=dict(r=0.158, z=0.598, h=0.05, knob=0.03),
    glaze=dict(z=0.14, wave=0.02, drips=11, drip_len=(0.03, 0.09), drip_w=(0.01, 0.018), tint=(0.92, 0.82, 0.7), honey=0.12),
    bands=[("band_vine", 0.2, 0.4, 0.24, 4), ("band_neck", 0.43, 0.505, 0.17, 3)],
    lip=0.575,
    tint=(0.96, 0.93, 0.9),
)

JUG = Pot(
    id="pots_b_jug", kind="pot", height=0.44, segments=16, wobble=0.012, wobble_freq=1.5, lean=2.0, lean_dir=20.0, rim=0.005, rim_band=0.05, sink=0.012, seed=53,
    profile=[(0.0, 0.0), (0.078, 0.0), (0.09, 0.005), (0.092, 0.024), (0.088, 0.04), (0.112, 0.08), (0.142, 0.14), (0.153, 0.2), (0.14, 0.26), (0.108, 0.305), (0.086, 0.335), (0.08, 0.365),
             (0.084, 0.395), (0.094, 0.418), (0.098, 0.43), (0.092, 0.438), (0.082, 0.44), (0.074, 0.432), (0.066, 0.39), (0.07, 0.3), (0.0, 0.25)],
    handles=[dict(a=200.0, z_top=0.4, z_bot=0.21, reach=0.05, w=0.052, t=0.036, k=1.0)],
    chips=[],
    crack=None,
    spout=dict(a=20.0, out=0.024, z0=0.38, z1=0.44),
    glaze=dict(z=0.1, wave=0.014, drips=8, drip_len=(0.02, 0.06), drip_w=(0.008, 0.014), tint=(0.96, 0.86, 0.72), honey=0.16),
    bands=[("band_garland", 0.1, 0.27, 0.15, 2)],
    lip=0.408,
    tint=(1.0, 0.95, 0.9),
)

BOWL = Pot(
    id="pots_b_bowl", kind="pot_small", height=0.2, segments=18, wobble=0.016, wobble_freq=1.6, lean=1.5, lean_dir=140.0, rim=0.004, rim_band=0.03, sink=0.008, seed=57,
    profile=[(0.0, 0.0), (0.075, 0.0), (0.085, 0.006), (0.09, 0.022), (0.128, 0.06), (0.16, 0.115), (0.176, 0.165), (0.18, 0.19), (0.174, 0.2), (0.165, 0.196), (0.15, 0.15), (0.115, 0.085), (0.0, 0.05)],
    handles=[],
    chips=[dict(a=300.0, z=0.196, r=0.176, up=2.0, size=0.018)],
    crack=None,
    fruit=[(0.056, 0.036, 0.115, 0.058), (-0.064, 0.05, 0.115, 0.055), (-0.006, -0.07, 0.112, 0.057), (0.0, 0.004, 0.158, 0.052)],
    glaze=dict(z=0.05, wave=0.008, drips=7, drip_len=(0.012, 0.03), drip_w=(0.006, 0.01), tint=(0.95, 0.85, 0.72), honey=0.1),
    bands=[("band_neck", 0.09, 0.16, 0.17, 3)],
    lip=0.176,
    tint=(0.98, 0.93, 0.88),
)

# pots_c: a big round pot, a little amphora, two cups, one tipped
ROUND_BIG = Pot(
    id="pots_c_round", kind="pot", height=0.56, segments=24, wobble=0.013, wobble_freq=1.4, lean=1.5, lean_dir=75.0, rim=0.004, rim_band=0.06, sink=0.016, seed=61,
    profile=[(0.0, 0.0), (0.1, 0.0), (0.114, 0.006), (0.118, 0.03), (0.114, 0.05), (0.16, 0.095), (0.218, 0.16), (0.256, 0.24), (0.262, 0.32), (0.236, 0.4), (0.18, 0.46), (0.146, 0.492),
             (0.142, 0.515), (0.15, 0.535), (0.156, 0.549), (0.151, 0.558), (0.14, 0.56), (0.129, 0.554), (0.118, 0.51), (0.135, 0.42), (0.0, 0.36)],
    handles=[],
    chips=[dict(a=210.0, z=0.556, r=0.146, up=3.0, size=0.024), dict(a=224.0, z=0.55, r=0.158, up=0.6, size=0.01)],
    crack=None,
    glaze=dict(z=0.12, wave=0.018, drips=10, drip_len=(0.03, 0.08), drip_w=(0.01, 0.018), tint=(0.94, 0.84, 0.72), honey=0.1),
    bands=[("band_spray", 0.13, 0.42, 0.26, 4)],
    lip=0.532,
    tint=(0.97, 0.92, 0.88),
    soot=0.3,
)

AMPHORA_SMALL = Pot(
    id="pots_c_amph", kind="pot", height=0.42, segments=20, wobble=0.012, wobble_freq=1.5, lean=2.4, lean_dir=300.0, rim=0.004, rim_band=0.04, sink=0.012, seed=63,
    profile=[(0.0, 0.0), (0.056, 0.0), (0.066, 0.005), (0.068, 0.022), (0.06, 0.038), (0.086, 0.08), (0.118, 0.14), (0.13, 0.2), (0.118, 0.255), (0.086, 0.295), (0.062, 0.32), (0.056, 0.35),
             (0.06, 0.38), (0.07, 0.402), (0.074, 0.412), (0.07, 0.418), (0.061, 0.42), (0.053, 0.413), (0.046, 0.36), (0.05, 0.28), (0.0, 0.24)],
    handles=[dict(a=60.0, z_top=0.37, z_bot=0.26, reach=0.036, w=0.036, t=0.028, k=1.0), dict(a=238.0, z_top=0.358, z_bot=0.272, reach=0.024, w=0.03, t=0.032, k=1.14)],
    chips=[dict(a=330.0, z=0.416, r=0.068, up=3.0, size=0.014)],
    crack=None,
    glaze=dict(z=0.09, wave=0.012, drips=8, drip_len=(0.02, 0.05), drip_w=(0.007, 0.012), tint=(0.97, 0.88, 0.74), honey=0.14),
    bands=[("band_garland", 0.11, 0.255, 0.13, 2)],
    lip=0.392,
    tint=(1.0, 0.96, 0.92),
)

CUP_B = Pot(
    id="pots_c_cup", kind="pot_small", height=0.12, segments=16, wobble=0.03, wobble_freq=1.7, lean=4.0, lean_dir=200.0, rim=0.003, rim_band=0.02, sink=0.005, seed=67,
    profile=[(0.0, 0.0), (0.038, 0.0), (0.048, 0.006), (0.052, 0.03), (0.058, 0.08), (0.062, 0.11), (0.058, 0.12), (0.052, 0.112), (0.044, 0.065), (0.0, 0.022)],
    handles=[],
    chips=[],
    crack=None,
    glaze=dict(z=0.045, wave=0.006, drips=4, drip_len=(0.006, 0.014), drip_w=(0.004, 0.006), tint=(0.95, 0.85, 0.75), honey=0.08),
    bands=[],
    lip=0.1,
    tint=(0.96, 0.92, 0.86),
)

CUP_C = Pot(
    id="pots_c_cup2", kind="pot_small", height=0.11, segments=16, wobble=0.034, wobble_freq=1.9, lean=2.0, lean_dir=40.0, rim=0.003, rim_band=0.02, sink=0.005, seed=69,
    profile=[(0.0, 0.0), (0.042, 0.0), (0.05, 0.005), (0.056, 0.03), (0.06, 0.07), (0.062, 0.102), (0.058, 0.11), (0.052, 0.103), (0.046, 0.06), (0.0, 0.02)],
    handles=[],
    chips=[],
    crack=None,
    glaze=dict(z=0.04, wave=0.006, drips=4, drip_len=(0.006, 0.014), drip_w=(0.004, 0.006), tint=(0.96, 0.88, 0.78), honey=0.1),
    bands=[("band_neck", 0.05, 0.095, 0.058, 1)],
    lip=0.09,
    tint=(1.0, 0.94, 0.88),
)

JAR_SMALL = Pot(
    id="jar_small", kind="pot", height=0.45, segments=24, wobble=0.012, wobble_freq=1.3, lean=1.8, lean_dir=150.0, rim=0.004, rim_band=0.05, sink=0.012, seed=71,
    profile=[(0.0, 0.0), (0.082, 0.0), (0.094, 0.006), (0.097, 0.026), (0.092, 0.044), (0.124, 0.085), (0.16, 0.145), (0.178, 0.205), (0.168, 0.265), (0.134, 0.312), (0.098, 0.345), (0.086, 0.368),
             (0.088, 0.395), (0.098, 0.42), (0.104, 0.436), (0.1, 0.446), (0.09, 0.45), (0.081, 0.445), (0.07, 0.405), (0.08, 0.32), (0.0, 0.27)],
    handles=[dict(a=75.0, z_top=0.37, z_bot=0.28, reach=0.036, w=0.042, t=0.032, k=1.0), dict(a=258.0, z_top=0.358, z_bot=0.292, reach=0.024, w=0.036, t=0.036, k=1.16)],
    chips=[dict(a=190.0, z=0.446, r=0.09, up=3.0, size=0.018)],
    crack=None,
    glaze=dict(z=0.11, wave=0.014, drips=9, drip_len=(0.02, 0.07), drip_w=(0.008, 0.014), tint=(0.92, 0.84, 0.72), honey=0.12),
    bands=[("band_spray", 0.11, 0.3, 0.17, 3)],
    lip=0.425,
    tint=(0.98, 0.93, 0.88),
)

PLANTER = Pot(
    # Doorsteps, the plaza's rim: a wide unglazed pot with a rolled rim and a band of thumb marks, salt bloom and algae on it, earth and herbs in it.
    id="planter", kind="pot", height=0.34, segments=24, wobble=0.018, wobble_freq=1.6, lean=2.1, lean_dir=30.0, rim=0.004, rim_band=0.04, sink=0.016, seed=73,
    profile=[(0.0, 0.0), (0.18, 0.0), (0.2, 0.008), (0.23, 0.05), (0.272, 0.12), (0.298, 0.2), (0.29, 0.262), (0.284, 0.285), (0.3, 0.3), (0.318, 0.318), (0.316, 0.333), (0.298, 0.34), (0.278, 0.33), (0.268, 0.3), (0.0, 0.25)],
    handles=[],
    chips=[dict(a=140.0, z=0.336, r=0.31, up=2.0, size=0.024)],
    crack=None,
    soil=dict(r=0.272, z=0.285),
    thumbs=dict(z=0.15, n=19, r=0.0195),
    glaze=dict(z=0.5, wave=0.002, drips=3, drip_len=(0.0, 0.0), drip_w=(0.01, 0.01), tint=(1.0, 1.0, 1.0), honey=0.0),
    bands=[],
    lip=None,
    tint=(0.92, 0.9, 0.88),
)

# The group's layout (old positions, Blender metres)
GROUPS = {
    "jar": [(JAR, (0.0, 0.0))],
    "pot_tall": [(AMPHORA_TALL, (0.0, 0.0))],
    "pots_a": [(AMPHORA_MID, (0.0, 0.0)), (ROUND, (0.38, 0.18)), (CUP, (0.22, 0.42))],
    "pots_b": [(STORAGE, (0.0, 0.0)), (JUG, (-0.42, 0.13)), (BOWL, (0.25, 0.4))],
    "pots_c": [(ROUND_BIG, (0.0, 0.0)), (AMPHORA_SMALL, (0.4, -0.12)), (CUP_B, (-0.3, 0.3)), (CUP_C, (-0.12, 0.42))],
    "jar_small": [(JAR_SMALL, (0.0, 0.0))],
    "planter": [(PLANTER, (0.0, 0.0))],
}


# ---------------------------------------------------------------- parts

def strap_handle(spec, h, i, high):
    """A strap handle pulled from the neck to the shoulder: both roots spread and go well inside the body, so nothing shows a cap. Built in the XZ plane, then turned to its angle."""
    rng = random.Random(spec.seed * 31 + i)
    zt, zb, reach = h["z_top"], h["z_bot"], h["reach"]
    prof = spec.profile
    # the body's radius at the roots, from the outside of the profile
    outer = [p for p in prof[1:] if p[0] > 0.0]
    top_i = max(range(len(prof)), key=lambda k: prof[k][1])

    def radius_at(z):
        best = prof[1][0]
        for k in range(1, top_i):
            r0, z0 = prof[k]
            r1, z1 = prof[k + 1]
            if z0 <= z <= z1:
                return r0 + (r1 - r0) * (z - z0) / max(z1 - z0, 1e-6)
        return best

    rt, rb = radius_at(zt), radius_at(zb)
    # (wave 2b: the point before the lower root dipped in toward the belly, then the tongue turned out along it: a fold in the tube, a dark notch up close.
    # It now lies halfway between its neighbours, so the handle comes down onto the belly in one curve.)
    # an arch, as the concept: out of the neck and a little up, round a tight shoulder, then a long fall to the belly, close to it. Roots go well inside.
    top = max(rt, rb) + reach
    arc = [(rt - 0.05, zt - 0.006), (rt + 0.2 * (top - rt), zt + 0.016), (rt + 0.62 * (top - rt), zt + 0.024), (top - 0.008, zt - 0.012), (top, zt - 0.36 * (zt - zb)), (rb + 0.56 * (top - rb), zb + 0.16 * (zt - zb)), (0.5 * (rb + 0.56 * (top - rb) + radius_at(zb - 0.012) + 0.016) + 0.006, 0.5 * (zb + 0.16 * (zt - zb) + zb - 0.012)), (radius_at(zb - 0.02) + 0.012, zb - 0.02), (radius_at(zb - 0.05) + 0.003, zb - 0.05), (radius_at(zb - 0.088) - 0.022, zb - 0.088)]
    k = h.get("k", 1.0)
    pts = [(p[0], rng.uniform(-0.003, 0.003), p[1]) for p in arc]
    h["_path"] = arc  # (the rope needs it)
    n_sec = 28 if high else 8
    sec = [(h["t"] * 0.5 * k * math.cos(a), h["w"] * 0.5 * k * math.sin(a)) for a in np.linspace(0, 2 * math.pi, n_sec, endpoint=False)]

    def root_scale(t):
        top_end = 1.0 + 0.9 * max(0.0, 1.0 - t / 0.16) ** 2
        tail = max(0.0, (t - 0.5) / 0.5)  # (wave 2b: from 0.62: the section stepped down where the handle met the belly, a shelf with a dark shadow under it)  # the lower end is pressed out to a tongue that sinks into the belly: a fillet in the silhouette too. (A spade spread wide read as a flap stuck on.)
        # (wave 2b: the tongue's end stayed half as thick as the handle and blunt, so where it went into the belly it left a dark notch up close;
        # it now thins to a third and narrows as it sinks)
        return (top_end * (1.0 - 0.66 * tail ** 1.3), top_end * (1.0 + 0.3 * math.sin(math.pi * min(1.0, tail * 1.3)) - 0.72 * tail * tail))

    ob = shapes.sweep(sec, pts, scale=root_scale, name=f"{spec.id}_h{i}", mat=SLOT, part=f"{spec.id}_h{i}", path_subdiv=8 if high else 2, up=(0, 1, 0))
    v = shapes.verts_of(ob)
    # (the neck's wall is about a centimetre: whatever goes further in is pressed back against the throat, or it shows in the mouth)
    inner = sorted((p[1], p[0]) for p in prof[top_i + 1:])
    rmin = np.interp(v[:, 2], [q[0] for q in inner], [q[1] for q in inner], left=0.0) + 0.012
    rr = np.maximum(np.hypot(v[:, 0], v[:, 1]), 1e-6)
    k_in = np.maximum(rmin / rr, 1.0)
    v[:, 0] *= k_in
    v[:, 1] *= k_in
    a = math.radians(h["a"])
    c, s = math.cos(a), math.sin(a)
    shapes.set_verts(ob, np.stack([v[:, 0] * c - v[:, 1] * s, v[:, 0] * s + v[:, 1] * c, v[:, 2]], 1))
    return ob


def seam_angle(segments):
    """The vertex column nearest the back (270 degrees)."""
    return round(270.0 / 360.0 * segments) * 360.0 / segments


def body_of(spec, high):
    """The lathe. The low poly rings pass through the profile's points; the high poly is the Catmull-Rom through the same points."""
    if high:
        # (the poles stay single points: a Catmull-Rom through them overshoots to r < 0, and the extra rings at r = 0 leave the mesh non-manifold for the Boolean)
        pts = [spec.profile[0]] + shapes.smooth_polyline(spec.profile[1:-1], 6) + [spec.profile[-1]]
        ob = shapes.lathe(pts, 280, name=spec.id, mat=SLOT, part=spec.id, seed=spec.seed, wobble=spec.wobble, wobble_freq=spec.wobble_freq, rim=spec.rim, rim_band=spec.rim_band)
    else:
        ob = shapes.lathe(spec.profile, spec.segments, name=spec.id, mat=SLOT, part=spec.id, seed=spec.seed, wobble=spec.wobble, wobble_freq=spec.wobble_freq, rim=spec.rim, rim_band=spec.rim_band)
    return ob


def chips_of(spec, ob, high):
    if not spec.chips:
        return 0
    centers, sizes, normals = [], [], []
    for c in spec.chips:
        a = math.radians(c["a"])
        centers.append(Vector((c["r"] * math.cos(a), c["r"] * math.sin(a), c["z"])))
        sizes.append(c["size"])
        normals.append(Vector((math.cos(a), math.sin(a), c["up"])).normalized())
    # (EXACT at both densities: MANIFOLD refuses silently on a mesh it doesn't like, and the same solver keeps the two cuts alike)
    return shapes.chip_at(ob, centers, sizes, seed=spec.seed + 5, normals=normals, solver="EXACT")


def _ss0(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def build_pot(spec, high=False):
    """[body, handle...]: base at z = -sink, chips cut, leaning. Same spec, same shape at both densities."""
    body = body_of(spec, high)
    if not high:
        # the lathe's metre UVs stay, for the paint
        body.data.uv_layers[0].name = "met"
        # the seam goes on the back, exactly on a column of vertices (before the lean moves them off the half plane)
        uv.seam_on_lathe(body, seam_angle(spec.segments))
    chips_of(spec, body, high)
    sp = getattr(spec, "spout", None)
    if sp:
        v = shapes.verts_of(body)
        th = np.arctan2(v[:, 1], v[:, 0])
        d = np.abs((th - math.radians(sp["a"]) + math.pi) % (2 * math.pi) - math.pi)
        k = np.exp(-((d / 0.42) ** 2)) * _ss0(sp["z0"], sp["z1"], v[:, 2])
        kside = np.exp(-(((d - 0.75) / 0.3) ** 2)) * _ss0(sp["z0"], sp["z1"], v[:, 2])
        rr = np.hypot(v[:, 0], v[:, 1])
        q = (rr + sp["out"] * k - 0.35 * sp["out"] * kside) / np.maximum(rr, 1e-5)
        v[:, 0] *= q
        v[:, 1] *= q
        shapes.set_verts(body, v)
    parts = [body]
    ld = getattr(spec, "lid", None)
    if ld:
        r, z, hh, kn = ld["r"], ld["z"], ld["h"], ld["knob"]
        prof = [(0.0, z - 0.012), (r * 0.8, z - 0.012), (r, z), (r * 0.94, z + 0.012), (r * 0.6, z + hh * 0.72), (kn * 0.8, z + hh), (kn, z + hh + 0.02), (kn * 1.08, z + hh + 0.036), (kn * 0.7, z + hh + 0.05), (0.0, z + hh + 0.052)]
        prof = prof if not high else [prof[0]] + shapes.smooth_polyline(prof[1:-1], 6) + [prof[-1]]
        lid = shapes.lathe(prof, 160 if high else 16, name=f"{spec.id}_lid", mat=SLOT, part=f"{spec.id}_lid", seed=spec.seed + 2, wobble=spec.wobble * 1.4, wobble_freq=1.6)
        parts.append(lid)
    sl = getattr(spec, "soil", None)
    if sl:
        prof = [(0.0, sl["z"] - 0.03), (sl["r"], sl["z"]), (sl["r"] * 0.5, sl["z"] + 0.03), (0.0, sl["z"] + 0.034)]
        soil = shapes.lathe(prof, 48 if high else 10, name=f"{spec.id}_soil", mat=SLOT, part=f"{spec.id}_soil", seed=spec.seed + 2, wobble=0.04, wobble_freq=2.3)
        if not high:
            soil.data.uv_layers[0].name = "met"
        parts.append(soil)
    for j, (fx, fy, fz, fr) in enumerate(getattr(spec, "fruit", ())):
        prof = [(0.0, -fr * 0.95), (fr * 0.55, -fr * 0.8), (fr, -fr * 0.1), (fr * 0.86, fr * 0.6), (fr * 0.34, fr * 0.92), (fr * 0.1, fr * 0.84), (0.0, fr * 0.86)]
        prof = prof if not high else [prof[0]] + shapes.smooth_polyline(prof[1:-1], 6) + [prof[-1]]
        fo = shapes.lathe(prof, 48 if high else 7, name=f"{spec.id}_fruit{j}", mat=SLOT, part=f"{spec.id}_fruit{j}", seed=spec.seed + 3 + j, wobble=0.05, wobble_freq=2.0, center=(fx, fy, fz))
        parts.append(fo)
    for i, h in enumerate(spec.handles):
        parts.append(strap_handle(spec, h, i, high))
    if getattr(spec, "rope_on", None) is not None:
        h = spec.handles[spec.rope_on]
        a = math.radians(h["a"])
        d = Vector((math.cos(a), math.sin(a), 0))
        # (on the falling limb, between the arch's 5th and 6th points: bound where it cracked)
        p0, p1 = h["_path"][4], h["_path"][5]
        q = (p0[0] + (p1[0] - p0[0]) * 0.25, p0[1] + (p1[1] - p0[1]) * 0.25)
        c = d * q[0] + Vector((0, 0, q[1]))
        tangent = (d * (p1[0] - p0[0]) + Vector((0, 0, p1[1] - p0[1]))).normalized()
        k = h.get("k", 1.0)
        rr = 0.5 * k * max(h["w"], h["t"]) - 0.004
        if high:
            rope = shapes.rope_lashing(tuple(c), tuple(tangent), rr, 4, 0.008, seed=spec.seed, name=f"{spec.id}_rope", mat=SLOT, part=f"{spec.id}_rope", steps=30, sides=10, tails=0.0)
        else:
            rope = shapes.rope_collar(tuple(c), tuple(tangent), rr, 4, 0.008, seed=spec.seed, name=f"{spec.id}_rope", mat=SLOT, part=f"{spec.id}_rope", seg=10)
        parts.append(rope)
        # its loose end hangs from the lower wrap
        out = d + Vector((0, 0, 0))
        t0 = c - tangent * 0.016 + out * (rr + 0.006)
        tail = shapes.sweep(shapes.circle_section(0.007, 8 if high else 4, 0.05, spec.seed), [tuple(t0), tuple(t0 + out * 0.012 + Vector((0.006, 0.004, -0.06))), tuple(t0 + out * 0.012 + Vector((0.012, -0.004, -0.13)))], scale=lambda t: 1.0 - 0.3 * t, name=f"{spec.id}_rope_tail", mat=SLOT, part=f"{spec.id}_rope_tail", path_subdiv=4 if high else 0)
        parts.append(tail)
    lean_dir = spec.lean_dir
    for o in parts:
        shapes.shear(o, spec.lean, lean_dir)
    shapes.snap_to_ground(parts, sink=spec.sink)
    for o in parts:
        shapes.apply_transform(o)
    return parts


def plan_of(asset, group):
    parts = []
    for spec, (x, y) in group:
        pr = spec.profile
        rmax = max(r for r, _ in pr)
        parts.append({"name": spec.id, "center": [x, y, spec.height * 0.5 - spec.sink], "size": [rmax * 2, rmax * 2, spec.height], "attach": "ground", "material": SLOT, "tol": 0.2})
        for i, h in enumerate(spec.handles):
            a = math.radians(h["a"])
            parts.append({"name": f"{spec.id}_h{i}", "center": [x + (rmax * 0.8) * math.cos(a), y + (rmax * 0.8) * math.sin(a), (h["z_top"] + h["z_bot"]) * 0.5], "size": [0.26, 0.12, h["z_top"] - h["z_bot"] + 0.07], "attach": spec.id, "material": SLOT, "tol": 1.2, "repeat": spec.id + "_handles"})
        if getattr(spec, "rope_on", None) is not None:
            h = spec.handles[spec.rope_on]
            parts.append({"name": f"{spec.id}_rope", "center": [x, y, h["z_top"] - 0.1], "size": [0.12, 0.12, 0.16], "attach": f"{spec.id}_h{spec.rope_on}", "material": SLOT, "tol": 6.0})
            parts.append({"name": f"{spec.id}_rope_tail", "center": [x + (rmax + h["reach"]) * math.cos(math.radians(h["a"])), y + (rmax + h["reach"]) * math.sin(math.radians(h["a"])), h["z_top"] - 0.2], "size": [0.03, 0.03, 0.13], "attach": f"{spec.id}_rope", "material": SLOT, "tol": 8.0})
        if getattr(spec, "lid", None):
            parts.append({"name": f"{spec.id}_lid", "center": [x, y, spec.lid["z"] + 0.03], "size": [spec.lid["r"] * 2, spec.lid["r"] * 2, 0.1], "attach": spec.id, "material": SLOT, "tol": 0.5})
        if getattr(spec, "soil", None):
            parts.append({"name": f"{spec.id}_soil", "center": [x, y, spec.soil["z"]], "size": [spec.soil["r"] * 2, spec.soil["r"] * 2, 0.06], "attach": spec.id, "material": SLOT, "tol": 0.5})
        for j, f in enumerate(getattr(spec, "fruit", ())):
            parts.append({"name": f"{spec.id}_fruit{j}", "center": [x + f[0], y + f[1], f[2]], "size": [f[3] * 2, f[3] * 2, f[3] * 2], "attach": spec.id, "material": SLOT, "tol": 0.8, "repeat": "fruit"})
    return {"asset": asset, "kind": group[0][0].kind, "budget_tris": [300, 3400], "ground": {"sink_min": 0.004, "sink_max": 0.06}, "parts": parts,
            "thresholds": {}}


# ---------------------------------------------------------------- masks shared by the high poly and the paint

class Masks:
    """The glaze edge and the arc-length table of a pot: functions of angle and height, so the raised edge in the high poly and the colour in the albedo agree."""

    def __init__(self, spec):
        self.spec = spec
        g = spec.glaze
        rng = random.Random(spec.seed * 3 + 1)
        self.drips = []
        # (wave 2b: drips spaced round the pot at random, all alike in width and length, made the edge a row of even scallops on the jar.
        # Now they gather where the pot was tipped while dipping: two or three runs of drips, a few loners, lengths from a bead to a long tongue.)
        n_d = max(3, int(g["drips"] * 0.55))
        runs = [rng.uniform(0, 2 * math.pi) for _ in range(rng.randint(2, 3))]
        for k in range(n_d):
            a = runs[k % len(runs)] + rng.gauss(0.0, 0.32) if rng.random() < 0.75 else rng.uniform(0, 2 * math.pi)
            ln = rng.uniform(*g["drip_len"]) * (0.25 + 1.1 * rng.random() ** 1.6)
            self.drips.append((a, rng.uniform(*g["drip_w"]) * rng.uniform(0.6, 1.5) / max(0.12, self.radius_at(g["z"])), ln))
        self.phase = [rng.uniform(0, 6.28) for _ in range(3)]
        # the edge's own wander: a few incommensurate waves of falling amplitude, not three fixed harmonics
        self.waves = [(f, rng.uniform(0.3, 1.0) / f ** 0.9, rng.uniform(0, 6.28)) for f in (1, 2, 3, 4, 6, 7, 9)]
        top_i = max(range(len(spec.profile)), key=lambda k: spec.profile[k][1])
        arc = [0.0]
        for i in range(1, len(spec.profile)):
            arc.append(arc[-1] + math.hypot(spec.profile[i][0] - spec.profile[i - 1][0], spec.profile[i][1] - spec.profile[i - 1][1]))
        self.tab_z = np.array([p[1] for p in spec.profile[:top_i + 1]])
        self.tab_s = np.array(arc[:top_i + 1])
        self.s_top = arc[top_i]
        # (the table must grow with z; the bottom pole and the foot ring can repeat a z)
        self.tab_z = np.maximum.accumulate(self.tab_z + np.arange(len(self.tab_z)) * 1e-6)
        cr = spec.crack
        self.crack = None
        if cr:
            rc = random.Random(spec.seed * 5)
            zs = np.linspace(cr["z_top"], cr["z_bot"], 9)
            ang = math.radians(cr["a"])
            wander = cr["wander"] / 0.2
            th = [ang]
            for _ in zs[1:]:
                th.append(th[-1] + rc.uniform(-wander, wander) * 0.28)
            self.crack = (zs, np.array(th))

    def radius_at(self, z):
        pr = self.spec.profile
        best = pr[1][0]
        for k in range(1, len(pr) - 1):
            if pr[k][1] <= z <= pr[k + 1][1]:
                t = (z - pr[k][1]) / max(pr[k + 1][1] - pr[k][1], 1e-6)
                return pr[k][0] + (pr[k + 1][0] - pr[k][0]) * t
        return best

    def s_of_z(self, z):
        return np.interp(z, self.tab_z, self.tab_s)

    def glaze_d(self, theta, z):
        """Metres above the glaze's lower edge (negative: bare clay). Waves plus drip tongues."""
        g = self.spec.glaze
        e = g["z"] + 1.25 * g["wave"] * sum(amp * np.sin(theta * f + ph) for f, amp, ph in self.waves)
        for a, w, ln in self.drips:
            d = np.abs((theta - a + math.pi) % (2 * math.pi) - math.pi) / w
            # a tongue: narrow neck, round end, longest at its centre
            e = e - ln * np.exp(-1.6 * d * d)
        return z - e

    def crack_d(self, theta, z):
        """Angular distance to the hairline crack, for the given height, and a mask of the heights it spans. Radians and 0..1."""
        if not self.crack:
            return None, None
        zs, th = self.crack
        t = np.interp(z, zs[::-1], th[::-1])
        d = np.abs((theta - t + math.pi) % (2 * math.pi) - math.pi)
        span = np.clip((zs[0] - z) * 80 + 1, 0, 1) * np.clip((z - zs[-1]) * 25, 0, 1)
        return d, span


def _ss(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- the high poly

def high_poly_of(spec, seed_offset=0):
    """Body and handles united by voxels; the handle roots smoothed into fillets; throwing rings, grog, thumb marks, the glaze's raised edge, the crack, a rough break in the chips."""
    parts = build_pot(spec, high=True)
    hi = shapes.join(parts, spec.id + "_high")
    voxel = float(np.clip(spec.height / 330.0, 0.0009, 0.003))
    from lib import sdf
    sdf.voxel_remesh(hi, voxel)
    masks = Masks(spec)
    # fillets: smooth where a handle root enters the body (a real fillet, about 2 cm, in the normals and the AO)
    roots = []
    for h in spec.handles:
        a = math.radians(h["a"])
        for z in (h["z_top"], h["z_bot"], h["z_bot"] - 0.045, h["z_bot"] - 0.085):  # (wave 2b: and down the tongue)
            r = masks.radius_at(z)
            roots.append((r * math.cos(a), r * math.sin(a), z - spec.sink))
    if roots:
        roots = np.array(roots)

        def near(p):
            d = np.min(np.linalg.norm(p[:, None, :] - roots[None, :, :], axis=2), axis=1)
            return (d < 0.075 * max(1.0, spec.height / 0.7)).astype(np.float64)

        shapes.smooth_verts(hi, iterations=int(26 * voxel / 0.002), factor=0.65, mask=near)
    # a band of thumb marks round the belly, each a real dent
    tb = getattr(spec, "thumbs", None)
    if tb:
        v0 = shapes.verts_of(hi)
        rb_ = masks.radius_at(tb["z"])
        cent = np.array([(rb_ * math.cos(2 * math.pi * k / tb["n"]), rb_ * math.sin(2 * math.pi * k / tb["n"]), tb["z"] - spec.sink + 0.004 * math.sin(k * 2.3)) for k in range(tb["n"])])
        dd = np.min(np.linalg.norm(v0[:, None, :] - cent[None, :, :], axis=2), axis=1)
        nt0 = np.empty(len(v0) * 3, np.float32)
        hi.data.vertex_normals.foreach_get("vector", nt0)
        shapes.set_verts(hi, v0 - nt0.reshape(-1, 3) * (np.clip(1.0 - dd / tb["r"], 0.0, 1.0) ** 0.8 * 0.009)[:, None])
    # (the potter's two thumb presses where the handle's lower root meets the belly)
    thumbs = []
    for h in spec.handles:
        a = math.radians(h["a"])
        d = np.array((math.cos(a), math.sin(a), 0.0))
        t = np.array((-math.sin(a), math.cos(a), 0.0))
        r = masks.radius_at(h["z_bot"]) + 0.004
        for sgn in (-1, 1):
            thumbs.append(d * r + t * sgn * h["w"] * 0.42 + np.array((0, 0, h["z_bot"] - 0.012 - spec.sink)))
    if thumbs:
        tp = np.array(thumbs)

        def thumb(p):
            dd = np.min(np.linalg.norm(p[:, None, :] - tp[None, :, :], axis=2), axis=1)
            return np.clip(1.0 - dd / 0.034, 0.0, 1.0) ** 2 * (3.0 - 2.0 * np.clip(1.0 - dd / 0.034, 0.0, 1.0))  # (wave 2b: wider, a smooth bowl: the 2.4 cm press 7 mm deep read as a dark gash up close)

        shapes.displace(hi, [{"kind": "fbm", "freq": 0.001, "amp": 0.0}], seed=1)
        vt = shapes.verts_of(hi)
        nt = np.empty(len(vt) * 3, np.float32)
        hi.data.vertex_normals.foreach_get("vector", nt)
        shapes.set_verts(hi, vt - nt.reshape(-1, 3) * (thumb(vt) * 0.0032)[:, None])
    # what's where
    v = shapes.verts_of(hi)
    theta = np.arctan2(v[:, 1], v[:, 0]) % (2 * math.pi)
    z = v[:, 2] + spec.sink
    rr = np.hypot(v[:, 0], v[:, 1])
    gd = masks.glaze_d(theta, z)
    glazed = _ss(-0.0012, 0.0012, gd)
    # the glaze's fat edge: a raised bead at the rim of the glaze; everything glazed is smoother
    bead = _ss(0.0, 0.002, gd) * (1.0 - _ss(0.002, 0.009, gd))
    nz = Noise(spec.seed + 100)
    scale = max(0.6, spec.height / 0.7)
    rough_w = 1.0 - 0.72 * glazed
    Pz = v.astype(np.float32)
    # throwing lines: strong on the neck and the lower belly
    shapes.displace(hi, [{"kind": "rings", "freq": 38.0 / scale, "amp": 0.00014, "wander": 1.8}], seed=spec.seed + 9)
    shapes.displace(hi, [{"kind": "fbm", "freq": 7.5 / scale, "amp": 0.0032 * scale, "octaves": 2}], seed=spec.seed + 10)  # thumb-sized undulation
    shapes.displace(hi, [{"kind": "fbm", "freq": 46.0, "amp": 0.0007, "octaves": 3}, {"kind": "voronoi", "freq": 150.0, "amp": 0.00035}], seed=spec.seed + 11, mask=lambda p: rough_w)  # grog in the bare clay
    # the glaze stands a hair proud, and fat at its edge
    shapes.displace(hi, [{"kind": "fbm", "freq": 0.001, "amp": 0.0}], seed=1)  # (keeps normals fresh)
    me = hi.data
    n = np.empty(len(me.vertices) * 3, np.float32)
    me.vertex_normals.foreach_get("vector", n)
    n = n.reshape(-1, 3).astype(np.float64)
    v = shapes.verts_of(hi)
    off = 0.00035 * glazed + 0.0011 * bead
    # slip paint stands proud: the strips' alpha, through the same mapping as the albedo
    for name, z0, z1, rref, wraps in spec.bands:
        strip = strip_alpha(name)
        if strip is None:
            continue
        s0, s1 = masks.s_of_z(z0), masks.s_of_z(z1)
        s = masks.s_of_z(z)
        vv = (s - s0) / max(s1 - s0, 1e-6)
        uvs = np.stack([theta / (2 * math.pi) * wraps, vv], 1)
        al = bake.sample_tiled(strip[..., None], uvs, (1.0, 1.0))[..., 0]
        al = al * ((vv > 0.0) & (vv < 1.0))
        off = off + 0.00045 * al
    # the hairline crack
    cd, span = masks.crack_d(theta, z)
    if cd is not None:
        widen = 0.0016 + 0.0016 * span
        cm = np.clip(1.0 - cd * np.maximum(rr, 0.05) / widen, 0.0, 1.0) * span * (rr > 0.09)
        off = off - 0.0024 * cm
    shapes.set_verts(hi, v + n * off[:, None])
    # a fresh break is rough: conchoidal steps
    centers = []
    for c in spec.chips:
        a = math.radians(c["a"])
        centers.append((c["r"] * math.cos(a), c["r"] * math.sin(a), c["z"] - spec.sink, c["size"]))
    if centers:
        cc = np.array(centers)

        def in_chip(p):
            d = np.linalg.norm(p[:, None, :] - cc[None, :, :3], axis=2) / (cc[None, :, 3] * 1.55)
            return _ss(1.05, 0.72, np.min(d, axis=1))

        # (conchoidal: long curved ridges from the ridged noise, grit on them; lumps would read as a stuck-on patch)
        shapes.displace(hi, [{"kind": "ridged", "freq": 34.0, "amp": 0.0048, "octaves": 3}, {"kind": "fbm", "freq": 130.0, "amp": 0.0007, "octaves": 2}], seed=spec.seed + 12, mask=in_chip)
    return hi


_STRIPS = {}
# The part of each strip's height that holds the motif (top, bottom as fractions): the rest is plain ground.
BAND_CROP = {"band_leaf": (0.24, 0.72), "band_neck": (0.32, 0.66), "band_vine": (0.05, 0.95), "band_spray": (0.04, 0.96), "band_garland": (0.1, 0.9)}


def strip_image(name):
    """(rgb, alpha) of a paint strip: the GPT image, seam-healed along its length, alpha from how far each pixel is from the flat terracotta it was painted on (a plain ground). Keeps colour unmixed: paint is composited on this pot's own clay."""
    if name in _STRIPS:
        return _STRIPS[name]
    path = os.path.join(INBOX, {"band_leaf": "props_02_band_leaf", "band_neck": "props_04_band_neck", "band_vine": "props_09_band_vine", "band_spray": "props_14_band_spray", "band_garland": "props_15_band_garland"}[name], name + ".png")
    if not os.path.exists(path):
        _STRIPS[name] = None
        print("pa_pottery: no strip yet:", path)
        return None
    import asset_textures as tex
    rgb = img.load(path)[..., :3]
    rgb = tex.heal(rgb, 0.08, axes="x")
    # the ground: the most common colour in the top and bottom rows (the model never hits the hex exactly)
    h = rgb.shape[0]
    edge = np.concatenate([rgb[: h // 14].reshape(-1, 3), rgb[-h // 14:].reshape(-1, 3)])
    g = np.median(edge, axis=0)
    d = np.linalg.norm(img.to_lin(rgb) - img.to_lin(g), axis=2)
    # chroma-ish distance: the ground varies in brightness, the paint in hue
    al = _ss(0.06, 0.15, d)
    # (and the strokes keep their dry-brush edge: no blur)
    c0, c1 = BAND_CROP.get(name, (0.0, 1.0))
    rgb_clean = rgb[int(h * c0):int(h * c1)].copy()
    _STRIPS[name] = (rgb_clean, al[int(h * c0):int(h * c1)].astype(np.float32))
    print(f"pa_pottery: strip {name}: ground {np.round(g * 255).tolist()}, painted {al.mean() * 100:.0f}%")
    return _STRIPS[name]


def strip_alpha(name):
    s = strip_image(name)
    return None if s is None else s[1]


# ---------------------------------------------------------------- the basket

BASKET_R = 0.3
RIM_R = 0.293
BASKET_H = 0.33
BASKET_PROFILE = [(0.0, 0.016), (0.18, 0.0), (0.215, 0.004), (0.242, 0.028), (0.268, 0.08), (0.287, 0.15), (0.297, 0.22), (0.3, 0.265)]
BASKET_INNER = [(0.279, 0.271), (0.262, 0.21), (0.24, 0.14), (0.2, 0.08), (0.0, 0.055)]
BASKET_LEAN = 1.8
BASKET_LEAN_DIR = 40.0


WEAVE_ROW = 0.0235  # (bold: the concept's weavers are 2-3 cm; finer ones turn to mush at the game camera)


def _weave_h(theta, s, seed, stakes=30, row=WEAVE_ROW):
    """Plain over-under weave on (angle, arc length): returns (height in metres, row id, stake phase). A geometry-derived surface, not a drawing: flat weavers over stakes, deep gaps between the rows."""
    nz = Noise(seed)
    P = np.stack([np.cos(theta) * 3.0, np.sin(theta) * 3.0, s * 9.0], 1).astype(np.float32)
    sw = s + 0.0038 * nz.fbm(P, 2)  # the rows wander
    k = sw / row
    ki = np.floor(k)
    f = k - ki
    # a weaver's section: rounded, with a dark gap between rows
    sect = np.sqrt(np.clip(1.0 - (2.0 * f - 1.0) ** 2, 0.0, 1.0))
    jphase = theta * stakes / (2 * math.pi)
    over = np.cos(math.pi * (jphase + ki))  # +1 where this row passes over a stake
    h = 0.0066 * sect ** 0.7 + 0.0044 * over * sect
    return h, ki, jphase


def ring_point(c, d, t, R, q):
    """Props wave 2: a point on a basket's hanging rope ring at angle q (0 = along t, pi/2 = up): it sags, the bottom longer than the top."""
    s = math.sin(q)
    sag = 1.0 + 0.32 * max(-s, 0.0)
    return c + t * (R * 0.92 * math.cos(q)) + Vector((0, 0, R * s * sag)) + d * (0.004 * math.sin(q * 2))


def basket_parts(high=False, seed=3):
    """Body (outer wall and inside, one lathe), base rim, braided top rim, two rope loops, broken strands. The weave itself is in the high poly and the bake; the rim and strands are real low poly geometry, the silhouette's relief."""
    nz_seed = seed + 200
    prof = BASKET_PROFILE + BASKET_INNER
    if high:
        return None
    body = shapes.lathe(prof, 24, name="basket", mat=SLOT, part="basket", seed=seed, wobble=0.016, wobble_freq=1.4, rim=0.0, rim_band=0.04)
    body.data.uv_layers[0].name = "met"
    uv.seam_on_lathe(body, seam_angle(24))
    parts = [body]
    # the rim: a thick braid, lumps resolved in the low poly so the outline is not a perfect ring
    n = 36
    pts = [(RIM_R * math.cos(a), RIM_R * math.sin(a), 0.272 + 0.003 * math.sin(a * 3 + 1)) for a in np.linspace(0, 2 * math.pi, n, endpoint=False)]
    # (wave 2: from 0.0155: the rim read rope-thick)
    rim = shapes.sweep(shapes.circle_section(0.0125, 7, 0.0, seed), pts, closed_path=True, name="basket_rim", mat=SLOT, part="basket_rim", cap_start=False, cap_end=False)
    parts.append(rim)
    # the foot ring: a coil under the wall
    pts = [(0.222 * math.cos(a), 0.222 * math.sin(a), 0.016) for a in np.linspace(0, 2 * math.pi, 26, endpoint=False)]
    foot = shapes.sweep(shapes.circle_section(0.017, 5, 0.0, seed + 1), pts, closed_path=True, name="basket_foot", mat=SLOT, part="basket_foot", cap_start=False, cap_end=False)
    parts.append(foot)
    # two hanging rings of twisted rope, bound to the rim
    rng = random.Random(seed + 7)
    for i, a0 in enumerate((math.radians(14.0), math.radians(197.0))):
        d = Vector((math.cos(a0), math.sin(a0), 0))
        t = Vector((-math.sin(a0), math.cos(a0), 0))
        R = 0.046 + i * 0.005
        c = d * 0.316 + Vector((0, 0, 0.27 - R))
        # (wave 2: the side ring was a plain torus: now it hangs, a drop longer than it is wide, and twists)
        path = [tuple(ring_point(c, d, t, R, q)) for q in np.linspace(0, 2 * math.pi, 24, endpoint=False)]
        loop = shapes.sweep(shapes.circle_section(0.0095, 5, 0.04, seed + i), path, closed_path=True, scale=lambda s_: 1.0 + 0.16 * math.sin(s_ * 2 * math.pi * 7.0), name=f"basket_loop{i}", mat=SLOT, part=f"basket_loop{i}", cap_start=False, cap_end=False)
        parts.append(loop)
    # broken strands poking out at the rim, clustered on one side: the story of a used basket
    for i in range(7):
        a = math.radians(250.0 + i * 13.0 + rng.uniform(-5, 5))
        d = Vector((math.cos(a), math.sin(a), 0))
        base = d * (0.292 + rng.uniform(-0.01, 0.01)) + Vector((0, 0, 0.268 + rng.uniform(-0.02, 0.01)))
        tip = base + d * rng.uniform(0.03, 0.085) + Vector((0, 0, rng.uniform(-0.03, 0.05))) + Vector((-d.y, d.x, 0)) * rng.uniform(-0.03, 0.03)
        mid = base.lerp(tip, 0.5) + Vector((0, 0, 0.008))
        st = shapes.sweep([(0.0035, -0.0015), (0.0035, 0.0015), (-0.0035, 0.0015), (-0.0035, -0.0015)], [tuple(base - d * 0.02), tuple(mid), tuple(tip)], scale=lambda t: 1.0 - 0.5 * t, name=f"basket_strand{i}", mat=SLOT, part=f"basket_strand{i}")
        parts.append(st)
    for o in parts:
        shapes.shear(o, BASKET_LEAN, BASKET_LEAN_DIR)
    shapes.snap_to_ground(parts, sink=0.012)
    for o in parts:
        shapes.apply_transform(o)
    return parts


def basket_plan():
    parts = [{"name": "basket", "center": [0, 0, 0.13], "size": [0.6, 0.6, 0.28], "attach": "ground", "material": SLOT, "tol": 0.15},
             {"name": "basket_rim", "center": [0, 0, 0.27], "size": [0.61, 0.61, 0.03], "attach": "basket", "material": SLOT, "tol": 0.3},
             {"name": "basket_foot", "center": [0, 0, 0.012], "size": [0.48, 0.48, 0.035], "attach": "basket", "material": SLOT, "tol": 0.3}]
    for i in range(2):
        a = math.radians((14.0, 197.0)[i])
        parts.append({"name": f"basket_loop{i}", "center": [0.33 * math.cos(a), 0.33 * math.sin(a), 0.22], "size": [0.12, 0.12, 0.11], "attach": "basket_rim", "material": SLOT, "tol": 1.2, "repeat": "loops"})
    for i in range(7):
        parts.append({"name": f"basket_strand{i}", "center": [0, 0, 0.28], "size": [0.1, 0.1, 0.05], "attach": "basket_rim", "material": SLOT, "tol": 8.0, "repeat": "strands"})
    return {"asset": "basket", "kind": "basket", "budget_tris": [300, 2800], "ground": {"sink_min": 0.002, "sink_max": 0.06}, "parts": parts}


def basket_high():
    """The real weave, on a dense grid, plus its strand colours as a vertex attribute (bake: "paint"). Geometry where it counts for the normals and the AO: real gaps, real over-under."""
    seed = 3
    prof = shapes.smooth_polyline(BASKET_PROFILE + BASKET_INNER, 6)
    # sample the whole profile by arc
    P = np.array(prof)
    seg = np.linalg.norm(np.diff(P, axis=0), axis=1)
    arc = np.concatenate([[0], np.cumsum(seg)])
    n_s = int(arc[-1] / 0.0018)
    n_a = int(2 * math.pi * BASKET_R / 0.0018)
    ss = np.linspace(0, arc[-1], n_s)
    rs = np.interp(ss, arc, P[:, 0])
    zs = np.interp(ss, arc, P[:, 1])
    th = np.linspace(0, 2 * math.pi, n_a, endpoint=False)
    TH, SS = np.meshgrid(th, ss)
    RR = np.interp(SS, arc, P[:, 0])
    ZZ = np.interp(SS, arc, P[:, 1])
    # the same wobble as the low poly
    from site_common import Noise as _N
    nz = _N(seed)
    Pn = np.stack([np.cos(TH.ravel()) * 1.4 * 0.8, np.sin(TH.ravel()) * 1.4 * 0.8, ZZ.ravel() * 2.0 + 0.3], 1).astype(np.float32)
    RR = RR * (1.0 + 0.016 * nz.fbm(Pn, 2).reshape(RR.shape))
    h, ki, jp = _weave_h(TH.ravel(), SS.ravel(), seed + 4)
    h = h.reshape(RR.shape)
    # the profile's normal in (r, z)
    dr = np.gradient(RR, axis=0)
    dz = np.gradient(ZZ, axis=0)
    ln = np.maximum(np.hypot(dr, dz), 1e-6)
    nr, nz_ = dz / ln, -dr / ln
    RH = RR + nr * h
    ZH = ZZ + nz_ * h
    X = RH * np.cos(TH)
    Y = RH * np.sin(TH)
    verts = np.stack([X.ravel(), Y.ravel(), ZH.ravel()], 1)
    # quads
    I, J = np.meshgrid(np.arange(n_s - 1), np.arange(n_a), indexing="ij")
    a = I * n_a + J
    b = I * n_a + (J + 1) % n_a
    c = (I + 1) * n_a + (J + 1) % n_a
    d = (I + 1) * n_a + J
    faces = np.stack([a.ravel(), b.ravel(), c.ravel(), d.ravel()], 1)
    faces = faces[ZZ[I.ravel(), J.ravel()] < 0.25]  # (a hole inside the coil, nobody sees it)
    me = bpy.data.meshes.new("basket_high")
    me.vertices.add(len(verts))
    me.vertices.foreach_set("co", verts.astype(np.float32).ravel())
    me.loops.add(faces.size)
    me.loops.foreach_set("vertex_index", faces.ravel().astype(np.int32))
    me.polygons.add(len(faces))
    me.polygons.foreach_set("loop_start", (np.arange(len(faces)) * 4).astype(np.int32))
    me.update(calc_edges=True)
    me.validate()
    me.shade_smooth()
    ob = bpy.data.objects.new("basket_high", me)
    bpy.context.scene.collection.objects.link(ob)
    # strand colours: straw tones per row and per stretch; the dyed band of moss rows at the wall's middle
    rng = np.random.RandomState(seed)
    rows = ki.astype(np.int64) % 997
    tone = rng.uniform(0.0, 1.0, 997)[rows]
    segid = (np.floor(jp / 2.0 + (ki % 2) * 0.5).astype(np.int64) + rows * 13) % 4099
    seg_tone = rng.uniform(-1.0, 1.0, 4099)[segid]
    straw = np.array(S(214, 176, 104), np.float32)
    honey = np.array(S(176, 124, 58), np.float32)
    pale = np.array(S(232, 208, 150), np.float32)
    rust = np.array(S(150, 88, 46), np.float32)
    col = straw[None] * (1 - tone[:, None]) + honey[None] * tone[:, None]
    col = col + (pale[None] - col) * np.clip(seg_tone[:, None] * 0.3 - 0.06, 0, 1)
    # (a third of the stretches are rust-brown willow with the bark on: the concept's strongest note)
    col = col + (rust[None] - col) * (np.clip(-seg_tone[:, None] * 1.6 - 0.9, 0, 1) * 0.8)
    z_v = ZZ.ravel()
    outer = SS.ravel() < arc[int(np.argmax(P[:, 1]))]
    over_c = np.cos(np.pi * (jp + ki))
    col = col * (0.72 + 0.28 * (0.5 + 0.5 * over_c))[:, None]
    # (the inside: one quiet tone of old straw, darker toward the floor; only the over-under pattern)
    in_k = (~outer)[:, None]
    deep = np.clip((0.27 - z_v) / 0.22, 0.0, 1.0)[:, None]
    inner_c = np.array(S(168, 128, 76), np.float32)[None] * (0.8 + 0.2 * tone[:, None]) * (1.0 - 0.45 * deep) * (0.7 + 0.3 * (0.5 + 0.5 * over_c))[:, None]
    col = np.where(in_k, inner_c, col)
    moss = np.array(S(116, 134, 62), np.float32)
    bark = np.array(S(112, 72, 42), np.float32)
    band_rows = ki.astype(np.int64)
    # (colour by whole rows, as a weaver changes strands: the row's own height, not the vertex's)
    row_z = (ki * WEAVE_ROW)
    s_of = np.interp(np.array([0.09, 0.19, 0.075, 0.205, 0.24]), P[:int(np.argmax(P[:, 1])) + 1, 1], arc[:int(np.argmax(P[:, 1])) + 1])
    is_moss = (row_z > s_of[0]) & (row_z < s_of[1]) & outer
    edge_low = (row_z > s_of[2]) & (row_z <= s_of[0]) & outer
    edge_high = (row_z >= s_of[1]) & (row_z < s_of[3]) & outer
    # (two rows of darker willow are all the pattern it has; the concept's is plain straw)
    col[edge_high] = (bark[None] * (0.95 + 0.3 * tone[edge_high, None]))
    # repairs: pale new strands laced over a worn patch, two of them, the basket's story
    th_v = TH.ravel()
    patch = np.zeros(len(z_v), bool)
    lift = np.zeros(len(z_v), np.float32)
    for (a0, w0, z0, z1) in ():
        dth = np.abs((th_v - a0 + math.pi) % (2 * math.pi) - math.pi)
        inside = (dth < w0) & (z_v > z0) & (z_v < z1) & outer
        wob = 0.12 * np.sin(z_v * 90.0 + a0) + 0.1 * np.sin(th_v * 31.0)
        hatch = (np.abs((((th_v + wob * 0.06) * 9.0) % 1.0) - 0.5) < 0.2) | (np.abs(((z_v / 0.036 + wob) % 1.0) - 0.5) < 0.2)
        patch |= inside & hatch
        lift[inside & hatch] = 0.0035
    col[patch] = col[patch] * 0.35 + np.array(S(206, 186, 138), np.float32) * (0.82 + 0.3 * tone[patch, None]) * 0.65
    V_ = verts.copy()
    V_[:, 0] += (nr.ravel() * lift) * np.cos(th_v)
    V_[:, 1] += (nr.ravel() * lift) * np.sin(th_v)
    V_[:, 2] += nz_.ravel() * lift
    me.vertices.foreach_set("co", V_.astype(np.float32).ravel())
    me.update()
    # gaps darken in the albedo a little too (dust in the weave)
    sect = np.clip(h.ravel() / 0.0052, 0.0, 1.0)
    col = col * (0.74 + 0.26 * sect[:, None])
    rgba = np.concatenate([np.clip(col, 0, 1), np.ones((len(col), 1), np.float32)], 1).astype(np.float32)
    attr = me.color_attributes.new("paint", "FLOAT_COLOR", "POINT")
    attr.data.foreach_set("color", rgba.ravel())
    objs = [ob]
    # the rim's and foot's strands: a twisted coil at full density; paint them straw too
    objs += _braid_high(RIM_R, 0.272, 0.0056, 0.0066, 30, seed + 1)  # (wave 2: from 0.0074, 0.0088, 26: rope-thick)
    objs.append(_coil_high([(0.222, 0.016, 0.017, 8, 2)], seed + 2))
    high_loops = basket_parts_high_extras()
    objs += high_loops
    for i, a0 in enumerate((math.radians(14.0), math.radians(197.0))):
        d_ = Vector((math.cos(a0), math.sin(a0), 0))
        t_ = Vector((-math.sin(a0), math.cos(a0), 0))
        R_ = 0.046 + i * 0.005
        objs += _rope_ring_high(d_ * 0.316 + Vector((0, 0, 0.27 - R_)), d_, t_, R_, 0.0095, seed + 20 + i, f"loop_rope{i}")
    for o in objs:
        shapes.shear(o, BASKET_LEAN, BASKET_LEAN_DIR)
    low = None
    # same snap as the low poly's: the lowest point of the low parts (0 - sink)
    return shapes_join_keep_paint(objs, "basket_high")


TALL_OUT = [(0.0, 0.012), (0.12, 0.0), (0.145, 0.004), (0.166, 0.03), (0.186, 0.09), (0.204, 0.17), (0.212, 0.26), (0.204, 0.35), (0.176, 0.44), (0.152, 0.505), (0.142, 0.55), (0.148, 0.59)]
TALL_IN = [(0.133, 0.592), (0.126, 0.55), (0.13, 0.49), (0.16, 0.4), (0.0, 0.36)]
TALL_LEAN = 1.5
TALL_LEAN_DIR = 310.0
TALL_RIM_Z = 0.594
TALL_RIM_R = 0.143


def _rope_ring_high(c, d, t, R_, r, seed, name):
    """A ring of three twisted strands for the bake (the old side ring was a plain torus). c centre, d and t the ring's plane (Vector), R_ the ring's radius."""
    out = []
    n = 90
    for k in range(3):
        pts = []
        for j in range(n):
            q = 2 * math.pi * j / n
            ph = 9.0 * q + 2 * math.pi * k / 3
            radial = (t * math.cos(q) + Vector((0, 0, 1)) * math.sin(q))
            pos = ring_point(c, d, t, R_, q) + radial * (r * 0.62 * math.cos(ph)) + d * (r * 0.62 * math.sin(ph))
            pts.append(tuple(pos))
        o = shapes.sweep(shapes.circle_section(r * 0.56, 8, 0.0, seed + k), pts, closed_path=True, name=f"{name}{k}", mat=SLOT, part=name, cap_start=False, cap_end=False)
        col = np.tile(np.array([*S(182, 148, 96), 1.0], np.float32), (len(o.data.vertices), 1))
        o.data.color_attributes.new("paint", "FLOAT_COLOR", "POINT").data.foreach_set("color", col.ravel())
        out.append(o)
    return out


TALL_LOOPS = ((math.radians(62.0), 0.034), (math.radians(246.0), 0.037))
REEDS = 15


def tall_reeds(high=False, seed=9):
    """A bundle of dry reeds standing in the basket: thin bent stalks with a seed head. Real geometry, three-sided: 22 triangles apiece."""
    rng = random.Random(seed)
    out = []
    for i in range(REEDS):
        a = rng.uniform(0, 2 * math.pi)
        r0 = rng.uniform(0.01, 0.1)
        base = Vector((r0 * math.cos(a), r0 * math.sin(a), 0.4))
        lean = Vector((math.cos(a), math.sin(a), 0)) * rng.uniform(0.03, 0.17) + Vector((rng.uniform(-0.04, 0.04), rng.uniform(-0.04, 0.04), 0))
        H = rng.uniform(0.54, 0.8)
        pts = [tuple(base), tuple(base + lean * 0.22 + Vector((0, 0, H * 0.5))), tuple(base + lean * 0.62 + Vector((0, 0, H * 0.82))), tuple(base + lean * 1.25 + Vector((0, 0, H)))]
        st = shapes.sweep(shapes.circle_section(rng.uniform(0.0042, 0.0058), 8 if high else 3, 0.0, seed + i), pts, scale=lambda t: 1.0 - 0.45 * t, name=f"reed{i}", mat=SLOT, part=f"reed{i}", path_subdiv=4 if high else 0)
        out.append(st)
        # the head: a slim plume along the stalk's last third
        p2, p3 = Vector(pts[2]), Vector(pts[3])
        tip = p3 + (p3 - p2) * 0.42 + Vector((lean.x, lean.y, 0)) * 0.1
        w = rng.uniform(0.016, 0.024)
        head = shapes.sweep(shapes.circle_section(w * 0.72, 10 if high else 4, 0.12, seed + 50 + i), [tuple(p2.lerp(p3, 0.4)), tuple(p3), tuple(tip)], scale=lambda t: max(0.08, min(1.0, t * 4.0) ** 0.6 * min(1.0, (1.0 - t) * 2.6) ** 0.7), name=f"reedh{i}", mat=SLOT, part=f"reedh{i}", path_subdiv=4 if high else 2)
        if high:
            shapes.displace(head, [{"kind": "fbm", "freq": 110.0, "amp": 0.0035, "octaves": 2}], seed=i)
        out.append(head)
    return out


def tall_parts(seed=5):
    prof = TALL_OUT + TALL_IN
    body = shapes.lathe(prof, 22, name="basket_tall", mat=SLOT, part="basket_tall", seed=seed, wobble=0.014, wobble_freq=1.5, rim=0.0, rim_band=0.04)
    body.data.uv_layers[0].name = "met"
    uv.seam_on_lathe(body, seam_angle(22))
    parts = [body]
    pts = [(TALL_RIM_R * math.cos(a), TALL_RIM_R * math.sin(a), TALL_RIM_Z + 0.002 * math.sin(a * 3 + 1)) for a in np.linspace(0, 2 * math.pi, 28, endpoint=False)]
    parts.append(shapes.sweep(shapes.circle_section(0.0125, 6, 0.0, seed), pts, closed_path=True, name="basket_tall_rim", mat=SLOT, part="basket_tall_rim", cap_start=False, cap_end=False))
    pts = [(0.153 * math.cos(a), 0.153 * math.sin(a), 0.012) for a in np.linspace(0, 2 * math.pi, 22, endpoint=False)]
    parts.append(shapes.sweep(shapes.circle_section(0.013, 4, 0.0, seed + 1), pts, closed_path=True, name="basket_tall_foot", mat=SLOT, part="basket_tall_foot", cap_start=False, cap_end=False))
    for i, (a0, R_) in enumerate(TALL_LOOPS):
        d = Vector((math.cos(a0), math.sin(a0), 0))
        c = d * (0.182 + R_ * 0.4) + Vector((0, 0, 0.47))
        path = [tuple(c + d * (R_ * math.cos(q)) + Vector((0, 0, R_ * math.sin(q)))) for q in np.linspace(0, 2 * math.pi, 12, endpoint=False)]
        parts.append(shapes.sweep(shapes.circle_section(0.0078, 4, 0.04, seed + i), path, closed_path=True, name=f"basket_tall_loop{i}", mat=SLOT, part=f"basket_tall_loop{i}", cap_start=False, cap_end=False))
    parts += tall_reeds()
    for o in parts:
        shapes.shear(o, TALL_LEAN, TALL_LEAN_DIR)
    shapes.snap_to_ground(parts, sink=0.012)
    for o in parts:
        shapes.apply_transform(o)
    return parts


def tall_plan():
    parts = [{"name": "basket_tall", "center": [0, 0, 0.29], "size": [0.42, 0.42, 0.6], "attach": "ground", "material": SLOT, "tol": 0.15},
             {"name": "basket_tall_rim", "center": [0, 0, 0.59], "size": [0.31, 0.31, 0.03], "attach": "basket_tall", "material": SLOT, "tol": 0.3},
             {"name": "basket_tall_foot", "center": [0, 0, 0.012], "size": [0.33, 0.33, 0.03], "attach": "basket_tall", "material": SLOT, "tol": 1.0}]
    for i in range(2):
        parts.append({"name": f"basket_tall_loop{i}", "center": [0, 0, 0.47], "size": [0.08, 0.08, 0.08], "attach": "basket_tall", "material": SLOT, "tol": 6.0, "repeat": "loops"})
    for i in range(REEDS):
        parts.append({"name": f"reed{i}", "center": [0, 0, 0.8], "size": [0.2, 0.2, 0.8], "attach": "basket_tall", "material": SLOT, "tol": 6.0, "repeat": "reeds"})
        parts.append({"name": f"reedh{i}", "center": [0, 0, 1.3], "size": [0.05, 0.05, 0.2], "attach": f"reed{i}", "material": SLOT, "tol": 20.0, "repeat": "heads"})
    return {"asset": "basket_tall", "budget_tris": [300, 2800], "ground": {"sink_min": 0.002, "sink_max": 0.06}, "parts": parts, "thresholds": {"coplanar_faces": 1.0}}


def tall_high(seed=5):
    """The weave at full density with strand colours: the basket's recipe on the taller profile, the moss band and the repair back in."""
    prof = shapes.smooth_polyline(TALL_OUT + TALL_IN, 6)
    P = np.array(prof)
    seg = np.linalg.norm(np.diff(P, axis=0), axis=1)
    arc = np.concatenate([[0], np.cumsum(seg)])
    n_s = int(arc[-1] / 0.0018)
    n_a = int(2 * math.pi * 0.212 / 0.0018)
    ss_ = np.linspace(0, arc[-1], n_s)
    th = np.linspace(0, 2 * math.pi, n_a, endpoint=False)
    TH, SS = np.meshgrid(th, ss_)
    RR = np.interp(SS, arc, P[:, 0])
    ZZ = np.interp(SS, arc, P[:, 1])
    nz = Noise(seed)
    Pn = np.stack([np.cos(TH.ravel()) * 1.5 * 0.8, np.sin(TH.ravel()) * 1.5 * 0.8, ZZ.ravel() * 2.0 + 0.3], 1).astype(np.float32)
    RR = RR * (1.0 + 0.014 * nz.fbm(Pn, 2).reshape(RR.shape))
    h, ki, jp = _weave_h(TH.ravel(), SS.ravel(), seed + 4, stakes=26)
    h = h.reshape(RR.shape)
    dr = np.gradient(RR, axis=0)
    dz = np.gradient(ZZ, axis=0)
    ln = np.maximum(np.hypot(dr, dz), 1e-6)
    nr, nz_ = dz / ln, -dr / ln
    RH = RR + nr * h
    ZH = ZZ + nz_ * h
    verts = np.stack([(RH * np.cos(TH)).ravel(), (RH * np.sin(TH)).ravel(), ZH.ravel()], 1)
    I, J = np.meshgrid(np.arange(n_s - 1), np.arange(n_a), indexing="ij")
    a = I * n_a + J
    b = I * n_a + (J + 1) % n_a
    c = (I + 1) * n_a + (J + 1) % n_a
    d = (I + 1) * n_a + J
    faces = np.stack([a.ravel(), b.ravel(), c.ravel(), d.ravel()], 1)
    me = bpy.data.meshes.new("tall_high")
    me.vertices.add(len(verts))
    me.vertices.foreach_set("co", verts.astype(np.float32).ravel())
    me.loops.add(faces.size)
    me.loops.foreach_set("vertex_index", faces.ravel().astype(np.int32))
    me.polygons.add(len(faces))
    me.polygons.foreach_set("loop_start", (np.arange(len(faces)) * 4).astype(np.int32))
    me.update(calc_edges=True)
    me.validate()
    me.shade_smooth()
    ob = bpy.data.objects.new("tall_high", me)
    bpy.context.scene.collection.objects.link(ob)
    rng = np.random.RandomState(seed)
    rows = ki.astype(np.int64) % 997
    tone = rng.uniform(0.0, 1.0, 997)[rows]
    segid = (np.floor(jp / 2.0 + (ki % 2) * 0.5).astype(np.int64) + rows * 13) % 4099
    seg_tone = rng.uniform(-1.0, 1.0, 4099)[segid]
    straw, honey, pale, rust = (np.array(S(*c_), np.float32) for c_ in ((186, 160, 112), (150, 116, 72), (206, 188, 146), (122, 84, 52)))
    col = straw[None] * (1 - tone[:, None]) + honey[None] * tone[:, None]
    col = col + (pale[None] - col) * np.clip(seg_tone[:, None] * 0.3 - 0.06, 0, 1)
    col = col + (rust[None] - col) * (np.clip(-seg_tone[:, None] * 1.6 - 0.9, 0, 1) * 0.7)
    z_v = ZZ.ravel()
    i_top = int(np.argmax(P[:, 1]))
    outer = SS.ravel() < arc[i_top]
    over_c = np.cos(np.pi * (jp + ki))
    col = col * (0.72 + 0.28 * (0.5 + 0.5 * over_c))[:, None]
    deep = np.clip((0.58 - z_v) / 0.2, 0.0, 1.0)[:, None]
    inner_c = np.array(S(116, 90, 58), np.float32)[None] * (0.8 + 0.2 * tone[:, None]) * (1.0 - 0.6 * deep)
    col = np.where((~outer)[:, None], inner_c, col)
    # the band: rows of old moss-stained weave round the belly, by whole rows
    row_s = ki * WEAVE_ROW
    s0, s1 = np.interp([0.205, 0.31], P[:i_top + 1, 1], arc[:i_top + 1])
    is_band = (row_s > s0) & (row_s < s1) & outer
    moss = np.array(S(118, 108, 80), np.float32)[None] * (0.8 + 0.4 * tone[:, None])
    col = np.where(is_band[:, None], moss, col)
    # the repair: a patch of darker strips, one side
    th_v = TH.ravel()
    dth = np.abs((th_v - 1.2 + math.pi) % (2 * math.pi) - math.pi)
    # (only some strands of a patch are the new, darker ones: a mend, not a hole)
    patch = (dth < 0.24 + 0.05 * np.sin(z_v * 60.0) + 0.04 * np.sin(z_v * 23.0)) & (z_v > 0.095) & (z_v < 0.175) & outer & (seg_tone > -0.25)
    col = np.where(patch[:, None], np.array(S(124, 94, 62), np.float32)[None] * (0.8 + 0.5 * tone[:, None]), col)
    sect = np.clip(h.ravel() / 0.0052, 0.0, 1.0)
    col = col * (0.74 + 0.26 * sect[:, None])
    rgba = np.concatenate([np.clip(col, 0, 1), np.ones((len(col), 1), np.float32)], 1).astype(np.float32)
    me.color_attributes.new("paint", "FLOAT_COLOR", "POINT").data.foreach_set("color", rgba.ravel())
    objs = [ob]
    objs += _braid_high(TALL_RIM_R, TALL_RIM_Z, 0.0062, 0.0072, 19, seed + 1)
    objs.append(_coil_high([(0.153, 0.012, 0.013, 8, 2)], seed + 2))
    for i, (a0, R_) in enumerate(TALL_LOOPS):
        d_ = Vector((math.cos(a0), math.sin(a0), 0))
        t_ = Vector((-math.sin(a0), math.cos(a0), 0))
        objs += _rope_ring_high(d_ * (0.182 + R_ * 0.4) + Vector((0, 0, 0.47)), t_, d_, R_, 0.0078, seed + i * 7, f"tall_rope{i}")
    for o in tall_reeds(True):
        c_ = np.tile(np.array([*S(176, 146, 94), 1.0], np.float32), (len(o.data.vertices), 1))
        o.data.color_attributes.new("paint", "FLOAT_COLOR", "POINT").data.foreach_set("color", c_.ravel())
        objs.append(o)
    for o in objs:
        shapes.shear(o, TALL_LEAN, TALL_LEAN_DIR)
    return shapes_join_keep_paint(objs, "tall_high")


def shapes_join_keep_paint(objs, name):
    for o in objs:
        shapes.apply_transform(o)
    vlo = min(shapes.verts_of(o)[:, 2].min() for o in objs)
    for o in objs:
        v = shapes.verts_of(o)
        v[:, 2] -= vlo + 0.012
        shapes.set_verts(o, v)
    return shapes.join(objs, name)


def _braid_high(R, z, strand_r, amp, plaits, seed):
    """Three strands plaited round a ring: real geometry for the bake, each with its own straw tone along its length."""
    rng = random.Random(seed)
    out = []
    n = int(2 * math.pi * R / 0.0028)
    for k in range(3):
        phase = 2 * math.pi * k / 3
        pts = []
        for j in range(n):
            th = 2 * math.pi * j / n
            ph = plaits * th + phase
            rr = R + amp * math.sin(ph)
            pts.append((rr * math.cos(th), rr * math.sin(th), z + 0.003 * math.sin(th * 3 + 1) + amp * 0.62 * math.sin(2 * ph)))
        o = shapes.sweep(shapes.circle_section(strand_r, 10, 0.0, seed + k), pts, closed_path=True, name=f"braid{k}", mat=SLOT, part="basket_rim", cap_start=False, cap_end=False)
        me = o.data
        v = shapes.verts_of(o)
        th = np.arctan2(v[:, 1], v[:, 0])
        tone = 0.5 + 0.5 * np.sin(th * (5 + 2 * k) + rng.uniform(0, 6))
        c0, c1 = np.array(S(226, 192, 128), np.float32), np.array(S(186, 142, 84), np.float32)
        col = c0[None] + (c1 - c0)[None] * tone[:, None]
        rgba = np.concatenate([col, np.ones((len(col), 1), np.float32)], 1).astype(np.float32)
        me.color_attributes.new("paint", "FLOAT_COLOR", "POINT").data.foreach_set("color", rgba.ravel())
        out.append(o)
    return out


def _coil_high(rings, seed):
    """A twisted coil: a torus whose section lumps twist round it: reads as rope or braid in the normals."""
    objs = []
    for (R, z, r, lumps, strands) in rings:
        n_a = int(2 * math.pi * R / 0.0016)
        n_b = 56
        th = np.linspace(0, 2 * math.pi, n_a, endpoint=False)
        ph = np.linspace(0, 2 * math.pi, n_b, endpoint=False)
        TH, PH = np.meshgrid(th, ph, indexing="ij")
        tw = PH * strands + TH * (lumps + 8) * strands
        strand = np.clip(np.abs(np.cos(tw * 0.5)) * 1.45, 0.0, 1.0) ** 0.9
        rr = r * (0.9 + 0.13 * strand)
        cx = R * (1.0) + rr * np.cos(PH)
        X = cx * np.cos(TH)
        Y = cx * np.sin(TH)
        Z = z + rr * np.sin(PH)
        verts = np.stack([X.ravel(), Y.ravel(), Z.ravel()], 1)
        I, J = np.meshgrid(np.arange(n_a), np.arange(n_b), indexing="ij")
        a = I * n_b + J
        b = ((I + 1) % n_a) * n_b + J
        c = ((I + 1) % n_a) * n_b + (J + 1) % n_b
        d = I * n_b + (J + 1) % n_b
        faces = np.stack([a.ravel(), b.ravel(), c.ravel(), d.ravel()], 1)
        me = bpy.data.meshes.new("coil")
        me.vertices.add(len(verts))
        me.vertices.foreach_set("co", verts.astype(np.float32).ravel())
        me.loops.add(faces.size)
        me.loops.foreach_set("vertex_index", faces.ravel().astype(np.int32))
        me.polygons.add(len(faces))
        me.polygons.foreach_set("loop_start", (np.arange(len(faces)) * 4).astype(np.int32))
        me.update(calc_edges=True)
        me.validate()
        me.shade_smooth()
        ob = bpy.data.objects.new("coil", me)
        bpy.context.scene.collection.objects.link(ob)
        # strand colour: pale straw, darker where the strands dive
        tone = strand.ravel()
        straw = np.array(S(232, 204, 148) if lumps == 14 else S(186, 140, 80), np.float32)
        dark = np.array(S(150, 112, 66) if lumps == 14 else S(112, 76, 42), np.float32)
        col = dark[None] + (straw[None] - dark[None]) * tone[:, None]
        rgba = np.concatenate([col, np.ones((len(col), 1), np.float32)], 1).astype(np.float32)
        attr = me.color_attributes.new("paint", "FLOAT_COLOR", "POINT")
        attr.data.foreach_set("color", rgba.ravel())
        objs.append(ob)
    return objs[0]


def basket_parts_high_extras():
    """Loops and strands at full density: the low poly's own paths, subdivided (subsurf), painted rope."""
    lows = basket_parts(False)
    keep = [o for o in lows if o["part"].startswith("basket_strand")]
    for o in lows:
        if o not in keep:
            shapes.remove(o)
    out = []
    # (the low parts were sheared and snapped; undo the snap by re-adding what the caller subtracts. They are close enough to bake, so they keep their own place)
    for o in keep:
        shapes.subsurf(o, 2)
        me = o.data
        rgba = np.tile(np.array([*S(188, 156, 102), 1.0], np.float32), (len(me.vertices), 1))
        attr = me.color_attributes.new("paint", "FLOAT_COLOR", "POINT")
        attr.data.foreach_set("color", rgba.ravel())
        # undo shear so the common shear in basket_high doesn't double it, and put back the sink the join will subtract
        shapes.shear(o, -BASKET_LEAN, BASKET_LEAN_DIR)
        out.append(o)
    return out


def basket_mound():
    """What the flowers grow out of: a low heap, part of the page (dark leaf litter): it closes the basket under the cards."""
    prof = [(0.0, 0.165), (0.1, 0.163), (0.18, 0.156), (0.222, 0.14), (0.225, 0.12), (0.0, 0.08)]
    ob = shapes.lathe(prof[::-1], 28, name="basket_mound", mat=SLOT, part="basket_mound", seed=9, wobble=0.035, wobble_freq=2.5)
    ob.data.uv_layers[0].name = "met"
    uv.seam_on_lathe(ob, seam_angle(28))
    return ob


# ---------------------------------------------------------------- the page: unwrap all, bake all, paint

KIND_BODY, KIND_HANDLE, KIND_ROPE, KIND_WEAVE, KIND_MOUND, KIND_FRUIT = 0, 1, 2, 3, 4, 5


def tag_layers(ob, pid, kind):
    """Second UV layer "zp": u = height above the ground, v = the piece's id. Baked through the atlas it tells each texel what it belongs to."""
    me = ob.data
    n = len(me.loops)
    vi = np.empty(n, np.int32)
    me.loops.foreach_get("vertex_index", vi)
    co = shapes.verts_of(ob)
    uvd = np.stack([co[vi, 2], np.full(n, pid * 10 + kind, np.float64)], 1)
    compat.set_uv_data(ob, uvd, "zp")
    compat.set_uv_data(ob, co[vi, :2], "xy")
    if "met" not in me.uv_layers:
        lay = me.uv_layers[0]
        lay.name = "met"


def _select_all_uv(ob):
    compat.select_only(ob)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="FACE")
    bpy.ops.mesh.select_all(action="SELECT")


def seam_ring(ob, n_path, n_sec):
    """A closed sweep (a ring) unrolls only with two cuts: one along the path, one around the section. Its vertices run path index x section index."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.verts.ensure_lookup_table()
    for e in bm.edges:
        a, b = sorted((e.verts[0].index, e.verts[1].index))
        ia, ja = a // n_sec, a % n_sec
        ib, jb = b // n_sec, b % n_sec
        if ja == 0 and jb == 0 and (ib - ia == 1 or (ia == 0 and ib == n_path - 1)):
            e.seam = True
        if ia == 0 and ib == 0:
            e.seam = True
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()


def uv_debug(low):
    """Which pieces did the unwrap fail on? Prints the share of zero-area UV triangles per loose part."""
    me = low.data
    uvs = compat.active_uv_data(low)[0]
    res = {}
    me.calc_loop_triangles()
    names = me.attributes.get("part_id")
    ids = np.empty(len(me.polygons), np.int32)
    names.data.foreach_get("value", ids)
    for t in me.loop_triangles:
        a, b, c = uvs[t.loops[0]], uvs[t.loops[1]], uvs[t.loops[2]]
        area = abs((b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1]))
        k = int(ids[t.polygon_index])
        r = res.setdefault(k, [0, 0])
        r[0] += 1
        r[1] += area < 1e-9
    return res


def unwrap_page(low, margin=0.004):
    """Seams from the marks and the closed-piece rule, unwrap into a new active layer "UVMap", equal texel density everywhere except what the camera can't see, packed."""
    me = low.data
    uvlay = me.uv_layers.new(name="UVMap")
    me.uv_layers.active = uvlay
    uvlay.active_render = True
    uv._seam_closed_islands(low)
    _select_all_uv(low)
    bpy.ops.uv.unwrap(method="MINIMUM_STRETCH", margin=margin)
    compat.uv_select_all(low)
    bpy.ops.uv.average_islands_scale()
    bpy.ops.uv.pack_islands(rotate=True, margin_method="FRACTION", margin=margin, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")
    return uv.stats(low, PAGE)


def _sw(path, size, tile_m, rough=(0.85, -0.08, 0.04), fallback=None):
    import asset_textures as tex
    p = path if os.path.exists(path) else fallback
    if p is None or not os.path.exists(p):
        return None
    src = img.load(p)[..., :3]
    return tex.process_swatch(src, tile_m, size, 0.8, rough)


def paint_page(low, pots, maps, maps_dir):
    """Albedo, roughness and the final ORM from the bakes. Colour comes from the GPT swatches and strips; masks from the bakes and the shared glaze functions."""
    import asset_textures as tex
    size = PAGE
    t0 = time.time()
    met = bake.uv_coords(low, "met", size)
    zp = bake.uv_coords(low, "zp", size)
    z, pid_raw = zp[..., 0], np.round(zp[..., 1]).astype(np.int32)
    pid, kind = pid_raw // 10, pid_raw % 10
    curv = maps["curvature"]["array"]
    wear, cavity = bake.masks_from_curvature(curv)
    ao = maps["ao"]["array"][..., 0]
    xy = bake.uv_coords(low, "xy", size)
    root_all = np.zeros(z.shape, np.float32)
    for spec, xoff, i in pots:
        top_i = max(range(len(spec.profile)), key=lambda k: spec.profile[k][1])
        pz = [p[1] + k * 1e-6 for k, p in enumerate(spec.profile[1:top_i + 1])]
        pr = [p[0] for p in spec.profile[1:top_i + 1]]
        dn = np.hypot(xy[..., 0], xy[..., 1]) - np.interp(z + spec.sink, pz, pr)
        root_all = np.where((pid == i) & (kind == KIND_HANDLE), 1.0 - _ss(0.006, 0.04, dn), root_all)
    for spec, xoff, i in pots:
        pm = (pid == i) & (kind == KIND_BODY)
        for h in spec.handles:
            a_h = math.radians(h["a"])
            for z_h in (h["z_top"], h["z_bot"], h["z_bot"] - 0.03, h["z_bot"] - 0.06, h["z_bot"] - 0.09):
                r_h = Masks(spec).radius_at(z_h)
                dr = np.sqrt((xy[..., 0] - r_h * math.cos(a_h)) ** 2 + (xy[..., 1] - r_h * math.sin(a_h)) ** 2 + (z + spec.sink - z_h) ** 2)
                root_all = np.where(pm, np.maximum(root_all, 1.0 - _ss(0.03, 0.075, dr)), root_all)
    cavity = cavity * (1.0 - root_all)
    wear = wear * (1.0 - root_all)
    ao = np.maximum(ao, 0.82 * root_all)
    nobj = maps["nobj"] * 2.0 - 1.0
    up = nobj[..., 2]
    # swatches
    clay, _, _, clay_h, _ = _sw(os.path.join(INBOX, "foundation_swatch_test", "fired_clay.png"), 1024, 0.8, (0.75, -0.06, 0.03))
    u_m, s_m = met[..., 0], met[..., 1]
    coords = np.stack([u_m, s_m], -1)
    # the clay: the GPT swatch through metre UVs, pulled to the concept's terracotta
    base = bake.sample_tiled(clay, coords, 0.8)[..., :3]
    rag = bake.sample_tiled(clay_h, coords, 0.8)[..., 0]
    # (the swatch runs orange: keep its variation, set its mean to the concept's muted terracotta)
    lin = img.to_lin(base)
    mean = img.to_lin(clay[..., :3]).reshape(-1, 3).mean(0)
    lin = (1.0 + (lin / mean - 1.0) * 0.45) * CLAY_LIN
    rough = np.full(lin.shape[:2], 0.86, np.float32)
    glaze_all = np.zeros(lin.shape[:2], np.float32)
    paint_all = np.zeros(lin.shape[:2], np.float32)
    H, W = lin.shape[:2]
    blush_page = img.blur(bake.sample_tiled(img.luma(clay)[..., None], np.stack([u_m * 0.16, z * 0.2], -1), 0.8)[..., 0], 9.0, wrap=False)
    blush_mid = float(np.median(blush_page))
    for spec, xoff, i in pots:
        mk = Masks(spec)
        m_body = (pid == i) & (kind == KIND_BODY)
        m_any = (pid == i) & (kind <= KIND_HANDLE)
        if not m_any.any():
            continue
        rmax = max(r for r, _ in spec.profile)
        circ = 2 * math.pi * rmax
        theta = (u_m / circ * 2 * math.pi) % (2 * math.pi)
        # handles: their own UVs are not around the pot: use the angle of their root, one value, so the glaze rule (a function of height) still works
        theta_h = theta.copy()
        zz = z + spec.sink
        layer = lin[m_any].copy()
        idx = np.where(m_any)
        # tint per pot
        layer = layer * np.array(spec.tint, np.float32)
        # paint: each strip through (angle, arc), undistorted
        pa = np.zeros(len(layer), np.float32)
        th_b = theta_h[idx]
        s_b = s_m[idx]
        is_body = m_body[idx]
        for name, z0, z1, rref, wraps in spec.bands:
            st = strip_image(name)
            if st is None:
                continue
            srgb, sa = st
            s0, s1 = mk.s_of_z(z0), mk.s_of_z(z1)
            vv = (s_b - s0) / max(s1 - s0, 1e-6)
            inside = (vv > 0.0) & (vv < 1.0) & is_body
            uvs = np.stack([th_b / (2 * math.pi) * wraps, vv], -1)
            col = bake.sample_tiled(srgb, uvs, (1.0, 1.0))[..., :3]
            al = bake.sample_tiled(sa[..., None], uvs, (1.0, 1.0))[..., 0] * inside
            # the strokes wear thin where the clay's height stands proud
            r_b = rag[idx]
            al = al * np.clip(1.15 - np.clip(r_b - 0.62, 0.0, 1.0) * 3.5, 0.0, 1.0)
            # (slip flakes: patches rubbed thin, the brush's ground showing, and the edge of every stroke broken by the clay's grain: never a stamp)
            big = bake.sample_tiled(img.luma(clay)[..., None], np.stack([u_m[idx] * 0.42 + 1.3, s_b * 0.42], -1), 0.8)[..., 0]
            big = np.clip((big - 0.5) * 4.0 + 0.5, 0.0, 1.0)
            al = al * (0.25 + 0.75 * _ss(0.18, 0.62, big)) * _ss(0.2, 0.44, r_b + 0.12)  # (wave 2: from 0.42 + 0.58: the sprays still read as neat stamps from 2 m)
            cl = img.to_lin(col)
            cl = img.luma(cl)[..., None] + (cl - img.luma(cl)[..., None]) * 0.62  # (the strips' greens and reds, keyed down to the world)
            cl = cl * 0.85 + layer * 0.15  # (wave 2: slip takes a little of the clay under it)
            layer = layer * (1 - al[..., None] * 0.86) + cl * (al[..., None] * 0.86)
            pa = np.maximum(pa, al)
        paint_all[idx] = pa
        # soot low down on the cooking pot
        if getattr(spec, "soot", 0.0):
            zz_b = zz[idx]
            soot = np.clip(1.0 - (zz_b - 0.03) / 0.13, 0.0, 1.0) ** 1.4 * spec.soot * np.clip(0.75 + rag[idx] * 0.7, 0.0, 1.0)
            layer = layer * (1 - soot[..., None] * 0.8) + S(26, 22, 20) * (soot[..., None] * 0.8)
        # glaze over it all, down to the wavering edge with its drips
        zz_b = zz[idx]
        gd = mk.glaze_d(th_b, zz_b)
        # handles carry glaze by height only
        gd = np.where(is_body, gd, zz_b - spec.glaze["z"])
        gl = _ss(-0.0015, 0.0015, gd)
        g_tint = np.array(spec.glaze["tint"], np.float32) * (1.0 - pa[..., None]) + np.array((0.98, 0.94, 0.86), np.float32) * pa[..., None]
        y0 = img.luma(layer)[..., None]
        glazed = (y0 + (layer - y0) * 1.02) * g_tint
        # (the glaze pools amber on the bare ground, in long runs from the shoulder; the cream slip keeps its colour under it: the concept's honey body against a brick foot)
        run = bake.sample_tiled(img.luma(clay)[..., None], np.stack([u_m[idx], zz_b * 0.09], -1), 0.8)[..., 0]
        run = np.clip((run - 0.5) * 5.0 + 0.5, 0.0, 1.0)
        hk = (spec.glaze.get("honey", 0.0) * (0.55 + 0.7 * run) * (1.0 - pa))[..., None]
        glazed = glazed * (1 - hk) + HONEY_LIN * hk
        # the glaze runs fat at its edge: bright honey, like the concept's drips (paint under it stays readable higher up)
        fat = (_ss(0.0, 0.0025, gd) * (1.0 - _ss(0.006, 0.022, gd)))[..., None]
        glazed = glazed * (1 - fat * 0.42) + HONEY_LIN * (fat * 0.42)
        layer = layer * (1 - gl[..., None]) + glazed * gl[..., None]
        glaze_all[idx] = gl
        # a thick cream slip dipped over the lip: a pale ring round the dark mouth from the game camera, thin and dry at its lower edge
        if getattr(spec, "lip", None) is not None and is_body.any():
            sl = mk.s_of_z(spec.lip)
            below = (s_b - sl) + (rag[idx] - 0.5) * 0.014 + 0.004 * np.sin(th_b * 7.0 + spec.seed)
            lp = _ss(-0.002, 0.004, below) * is_body * (1.0 - _ss(mk.s_top + 0.004, mk.s_top + 0.034, s_b))
            lpk = (lp * _ss(0.3, 0.52, rag[idx] + 0.14 * (1.0 - _ss(0.0, 0.012, mk.s_top - s_b))) * 0.92)[..., None]  # (the slip is worn through on the lip's own edge, in the grain)
            layer = layer * (1 - lpk) + (CREAM_LIN * (0.92 + 0.14 * (rag[idx] - 0.5)[..., None])) * lpk
            pa = np.maximum(pa, lp)
        # fire clouds: the kiln's big soft blushes, darker and redder on one side
        blush = blush_page[idx]
        blush = np.clip((blush - blush_mid) * 4.0 + 0.5, 0.0, 1.0)[..., None]
        layer = layer * (1.0 - 0.28 * blush * (1.0 - 0.7 * pa[..., None])) * (1.0 + np.array((0.03, -0.02, -0.04), np.float32) * blush)
        # salt bloom on what's never been glazed: pale patches on the belly, algae low down
        if spec.glaze["z"] > spec.height:
            bloom = np.clip((bake.sample_tiled(img.luma(clay)[..., None], np.stack([u_m[idx] * 0.5, zz_b * 0.5], -1), 0.8)[..., 0] - 0.47) * 6.0, 0.0, 1.0)[..., None]
            layer = layer * (1 - bloom * 0.46) + S(196, 176, 150) * (bloom * 0.46)
        # the bare foot below the glaze: paler, raw, chalky
        bare = (1.0 - gl)[..., None]
        bare_k = 0.3 if spec.glaze["z"] > spec.height else 0.75  # (an unglazed pot keeps its clay and its bloom: only the foot rim is chalky)
        layer = layer * (1 - bare * bare_k) + (S(206, 130, 86) * (0.85 + 0.4 * rag[idx][..., None])) * (bare * bare_k)
        lin[idx] = layer
    # rope and straw parts: the weave swatch
    weave = _sw(os.path.join(INBOX, "props_07_weave_swatch", "weave_wicker.png"), 1024, 0.4, (0.85, -0.05, 0.03))
    if weave is None:
        weave = _sw(os.path.join(lib.TEXTURES, "village", "village_wattle.png"), 1024, 0.5, (0.85, -0.05, 0.03))
    weave_a = weave[0]
    m_rope = kind == KIND_ROPE
    if m_rope.any():
        wc = bake.sample_tiled(weave_a, coords * 3.0, 0.4)[..., :3]
        rope_y = img.luma(img.to_lin(wc))[..., None]
        lin[m_rope] = (S(194, 148, 88) * (0.5 + 1.1 * rope_y))[m_rope]
        rough[m_rope] = 0.9
    # the basket: strand colours baked from the real weave, the swatch's fine grain on top
    m_weave = kind == KIND_WEAVE
    if m_weave.any():
        paint = maps["paint"][..., :3].copy()
        miss = paint.sum(-1) < 0.12  # (wave 2: from 0.01: rays that grazed the braid's inside came back near-black, black blobs on the rim)
        paint[miss] = S(190, 158, 104)
        grain = bake.sample_tiled(img.luma(weave_a)[..., None], coords, 0.08)[..., 0]
        grain = grain / max(float(grain.mean()), 1e-3)
        lin[m_weave] = np.clip(paint[m_weave] * (0.72 + 0.28 * grain[m_weave][..., None]), 0, 1)
        # (wave 2: black blobs on the inner rim and behind the side ring, from rays caught between the rim's braid and the wall:
        # a weave is never black in its albedo; the AO does the shading)
        floor_c = S(120, 96, 62) * (0.8 + 0.4 * grain)[..., None]
        lin = np.where(m_weave[..., None], np.maximum(lin, floor_c), lin)
        rough[m_weave] = 0.88
    m_mound = kind == KIND_MOUND
    if m_mound.any():
        lin[m_mound] = S(70, 52, 32) * (0.62 + 0.76 * rag[m_mound][..., None])
        rough[m_mound] = 1.0
    # windfall fruit in the bowl
    m_fr = kind == KIND_FRUIT
    if m_fr.any():
        fr_n = bake.sample_tiled(img.luma(clay)[..., None], coords * 3.0, 0.8)[..., 0]
        fr_c = S(156, 84, 44)[None, None] * (1 - _ss(0.4, 0.6, fr_n))[..., None] + S(170, 130, 62)[None, None] * _ss(0.4, 0.6, fr_n)[..., None]
        lin[m_fr] = fr_c[m_fr]
        rough[m_fr] = 0.7
    # ---- story and weather, on pottery
    m_pot = kind <= KIND_HANDLE
    # edge wear: pale raw clay where hands and knocks reach it (lips, handles, foot rim)
    pale = S(204, 164, 124)
    chip_mask = maps["chipped"]
    k_wear = np.clip(wear * 0.72 * (0.45 + 0.9 * np.clip(rag * 1.6 - 0.3, 0, 1)), 0.0, 0.9)[..., None]
    lin = np.where(m_pot[..., None], lin * (1 - k_wear) + pale * k_wear, lin)
    glaze_vis = glaze_all * (1.0 - np.clip(wear * 0.9, 0, 1))
    # a fresh break: the clay's own body, grainy and a little paler than the skin, its edge not ruled, dirtier in its hollows; nothing bright
    # (the clay all the way through: the body colour, a little paler and drier, dark only deep in the fracture)
    body = (1.0 + (img.to_lin(bake.sample_tiled(clay, coords * 2.3, 0.8)[..., :3]) / img.to_lin(clay[..., :3]).reshape(-1, 3).mean(0) - 1.0) * 0.3) * S(168, 116, 86)
    body = body * np.array((0.96, 0.92, 0.9), np.float32)  # (the break is the foot's own raw clay: a bite, not a plate)
    k = np.clip((chip_mask * (1.0 + (rag - 0.5) * 1.6) - 0.14) * 5.0, 0.0, 1.0)[..., None]
    body = body * (0.74 + 0.3 * np.clip(ao * 1.15, 0.0, 1.0))[..., None] * (0.62 + 0.76 * rag)[..., None]
    lin = np.where(m_pot[..., None], lin * (1 - k) + body * k, lin)
    glaze_vis = glaze_vis * (1.0 - k[..., 0])
    # the hairline: dark
    grime = np.clip(cavity * 0.6, 0.0, 0.55)[..., None]
    dirt = S(70, 46, 30)
    lin = np.where(m_pot[..., None], lin * (1 - grime) + dirt * grime, lin)
    # rain: pale mineral runs falling from the shoulder, darker damp at the foot, clustered on the weather side
    u_w = u_m
    sw_y = img.luma(clay)
    streak = bake.sample_tiled(sw_y[..., None], np.stack([u_w, z * 0.07], -1), 0.8)[..., 0]
    streak = img.blur(streak, 2.0, wrap=False)
    st = np.clip((streak - float(np.median(streak)) - 0.02) * 9.0, 0.0, 1.0) * m_pot
    st *= np.clip(up * -2.0 + 1.0, 0.0, 1.0) * 0.5 + 0.5  # on the falling faces
    # moss-green algae in the same runs, only low and on one side of each pot (seen by the shader's hue variation too)
    green = np.clip((streak - float(np.median(streak)) - 0.05) * 7.0, 0.0, 1.0) * m_pot
    side = 0.5 + 0.5 * np.sin(u_m / 0.28 + 2.2)
    for spec, xoff, i in pots:
        pm = pid == i
        if not pm.any():
            continue
        zk = (z / max(spec.height, 0.1))
        green = np.where(pm, green * np.clip((0.62 - zk) * 3.5, 0.0, 1.0) * side, green)
        st = np.where(pm, st * np.clip((0.75 - zk) * 3.0, 0.0, 1.0), st)
    lin = lin * (1 - st[..., None] * 0.2) + S(176, 154, 118) * (st[..., None] * 0.2)
    moss = S(84, 104, 54)
    lin = lin * (1 - green[..., None] * 0.34) + moss * (green[..., None] * 0.34)
    # dust: pale ash on the up-facing shoulder and lip, in the glaze's dull patches
    dust_n = bake.sample_tiled(sw_y[..., None], coords * 0.5, 0.8)[..., 0]
    dust = np.clip(up * 1.4 - 0.45, 0.0, 1.0) * np.clip(0.3 + (dust_n - 0.5) * 3.0, 0.0, 1.0) * m_pot * (z > 0.05)
    lin = lin * (1 - dust[..., None] * 0.26) + S(204, 180, 140) * (dust[..., None] * 0.26)
    # the throat: dark smoke and old oil, the mouth reads as a black opening from the high camera
    throat = np.zeros_like(z)
    for spec, xoff, i in pots:
        pm = (pid == i) & (kind == KIND_BODY)
        if not pm.any():
            continue
        mk = Masks(spec)
        inside = s_m > mk.s_top + 0.012
        dep = np.clip((s_m - mk.s_top - 0.012) / 0.06, 0.0, 1.0)
        throat = np.where(pm & inside, dep, throat)
    lin = lin * (1 - throat[..., None] * 0.85) + S(26, 20, 16) * (throat[..., None] * 0.85)
    # the foot: earth splashed up by rain, the contact dark: a low band that fades up, patchy; it joins the ground the pot stands on
    foot = np.zeros_like(z)
    for spec, xoff, i in pots:
        pm = (pid == i)
        if not pm.any():
            continue
        hh = 0.025 + 0.035 * spec.height
        foot = np.where(pm, np.clip(1.0 - np.maximum(z, 0.0) / hh, 0.0, 1.0) ** 1.3, foot)
    foot = foot * np.clip(0.55 + (rag - 0.4) * 1.5, 0.0, 1.0)
    earth = S(74, 56, 40)
    lin = lin * (1 - foot[..., None] * 0.55) + earth * (foot[..., None] * 0.55)
    # ---- roughness
    r_b = rough
    r = 0.86 + (rag - 0.5) * 0.14
    r = r * (1 - glaze_vis) + (0.46 + np.clip(dust * 0.5 + st * 0.3 + foot * 0.4, 0, 0.5) + (rag - 0.5) * 0.1) * glaze_vis
    r = np.where(kind <= KIND_HANDLE, r, r_b)
    r = np.clip(r + chip_mask * 0.2, 0.25, 1.0)
    albedo = img.to_srgb(np.clip(lin, 0, 1))
    print("albedo range:", tex.albedo_range(albedo), f"paint {time.time() - t0:.1f} s")
    # fill what's outside every island so mips don't bleed black
    cover = (zp[..., 1] > 0.0) | (z != 0.0)
    alb_path = os.path.join(maps_dir, "pa_pottery.png")
    img.save(alb_path, albedo)
    orm_path = os.path.join(maps_dir, "pa_pottery_orm.png")
    ao_page = np.where((kind == KIND_WEAVE) | (kind == KIND_ROPE), 0.5 + 0.5 * ao, ao * 0.84 + 0.16)
    ao_page = np.where(kind == KIND_MOUND, 0.85, ao_page)
    n2, a2, r2 = clean_page(maps["normal"]["array"][..., :3], np.clip(ao_page, 0, 1), r)
    # (flat normal only on the handle's own root, whose rays start inside the body; the body keeps its fillet's normals)
    rn = np.where(kind == KIND_HANDLE, root_all, np.where(kind == KIND_BODY, _ss(0.35, 0.8, root_all), 0.0))[..., None]
    n2 = n2 * (1.0 - rn) + np.array((0.5, 0.5, 1.0), np.float32) * rn
    # (wave 2: black blobs under the basket's rim and behind its side rings were the normal bake catching the inside of the
    # rim's braid and the ring's strands, normals turned away from the light: on the weave, a normal that leans past 60
    # degrees, or sits in a crevice the AO calls closed, goes flat)
    bad = ((kind == KIND_WEAVE) & ((n2[..., 2] < 0.75) | (ao < 0.22)))[..., None].astype(np.float32)
    n2 = n2 * (1.0 - bad) + np.array((0.5, 0.5, 1.0), np.float32) * bad
    bake.pack_orm(a2, r2, 0.0, orm_path)
    n_path = os.path.join(maps_dir, "pa_pottery_n.png")
    img.save(n_path, n2)
    return alb_path, n_path, orm_path


def clean_page(n_rgb, ao, rough, glow=None):
    """Outside the islands (past the bake's margin) a normal bake is black and AO is 0: the mips would bleed them into every island's edge, which reads as dark seams and dull pieces from far away. Flat normal, open AO, mid roughness there."""
    outside = n_rgb.sum(-1) < 0.02
    n2 = n_rgb.copy()
    n2[outside] = (0.5, 0.5, 1.0)
    a2 = ao.copy()
    a2[outside] = 1.0
    r2 = rough.copy()
    r2[outside] = 0.85
    return n2, a2, r2


def cavity_free(curv):
    c = curv[..., 0] if curv.ndim == 3 else curv
    return np.clip((c - 0.25) / 0.5, 0.0, 1.0)


# ---------------------------------------------------------------- run

def transfer_chipped(low):
    """(shapes.chip_at flagged the broken faces as float "chipped"; join leaves faces of other parts without it: Blender zeroes it, good.)"""
    if "chipped" not in low.data.attributes:
        a = low.data.attributes.new("chipped", "FLOAT", "FACE")


def translate(ob, x):
    v = shapes.verts_of(ob)
    v[:, 0] += x
    shapes.set_verts(ob, v)


def apply_group_offset(parts, x, y):
    for o in parts:
        v = shapes.verts_of(o)
        v[:, 0] += x
        v[:, 1] += y
        shapes.set_verts(o, v)


def seam_all(ob):
    """One seam per lathe, at the back, and the closed-piece rule does the rest."""
    uv.seam_on_lathe(ob, 268.0)


ALL = ARGS.get("assets", "jar,pot_tall,pots_a,basket,pots_b,pots_c,jar_small,basket_tall,planter").split(",")


def contact_spots(asset):
    """Where a piece touches the ground: (x, y, foot radius), for the dark ring."""
    if asset == "basket":
        return [(0.0, 0.0, 0.24)]
    if asset == "basket_tall":
        return [(0.0, 0.0, 0.165)]
    return [(x, y, max(r for r, z in spec.profile if z < 0.06 * spec.height + 0.01) * 1.02) for spec, (x, y) in GROUPS[asset]]


def build_group(asset, reports=True):
    """Low parts of one asset, in its own frame."""
    if asset == "basket":
        return basket_parts()
    if asset == "basket_tall":
        return tall_parts()
    parts = []
    for spec, (x, y) in GROUPS[asset]:
        ps = build_pot(spec)
        apply_group_offset(ps, x, y)
        parts += ps
    return parts


def rubric():
    return rig.RUBRICS["prop"]


CONCEPTS = {"jar": os.path.join(INBOX, "foundation_turnaround_test", "jar_turnaround.png"), "pot_tall": os.path.join(INBOX, "props_05_amphora_turn", "amphora_turn.png"),
            "pots_a": None, "basket": os.path.join(INBOX, "props_08_basket_turn", "basket_turn.png"), "basket_tall": os.path.join(INBOX, "props_r_basket_tall", "basket_tall.png")}


def main():
    t0 = time.time()
    os.makedirs(OUT, exist_ok=True)
    only = ARGS.get("only", ",".join(ALL)).split(",")
    lib.reset()
    if "fast" in ARGS:
        for a in only:
            lib.reset()
            parts = build_group(a)
            pl = basket_plan() if a == "basket" else tall_plan() if a == "basket_tall" else plan_of(a, GROUPS[a])
            rep = report.check(parts, pl, out=os.path.join(OUT, f"{a}_report.json"))
            c = CONCEPTS.get(a)
            rig.critique_sheet(parts, os.path.join(OUT, f"{a}_fast.png"), a.upper() + ", FAST", c if c and os.path.exists(c) else None, builder=lambda s: build_group(a), report=rep, rubric=rubric(), fast=True)
        print(f"fast: {time.time() - t0:.0f} s")
        return
    results = {"reports": {}}
    # 4: reports on the separate parts, each asset alone
    for a in only:
        lib.reset()
        parts = build_group(a)
        pl = basket_plan() if a == "basket" else tall_plan() if a == "basket_tall" else plan_of(a, GROUPS[a])
        rep = report.check(parts, pl, out=os.path.join(OUT, f"{a}_report.json"))
        results["reports"][a] = {"pass": rep["pass"], "failed": rep["failed"]}
    # the page
    lib.reset()
    offsets = {a: 6.0 * k for k, a in enumerate(ALL)}
    lows, highs = [], []
    pots = []
    pid = 0
    for a in ALL:
        x = offsets[a]
        if a == "basket":
            parts = basket_parts()
            parts.append(basket_mound())
            for o in parts:
                nm = o.get("part", o.name)
                kind = KIND_WEAVE
                if nm == "basket_mound":
                    kind = KIND_MOUND
                tag_layers(o, 90, kind)
                if nm == "basket_rim":
                    seam_ring(o, 36, 7)  # (thin, round section)
                if nm == "basket_foot":
                    seam_ring(o, 26, 5)
                if nm.startswith("basket_loop"):
                    seam_ring(o, 20, 5)
                translate(o, x)
                o["asset"] = a
                lows.append(o)
            hb = basket_high()
            translate(hb, x)
            highs.append(hb)
            continue
        if a == "basket_tall":
            for o in tall_parts():
                nm = o.get("part", o.name)
                tag_layers(o, 91, KIND_ROPE if nm.startswith("reed") else KIND_WEAVE)
                if nm == "basket_tall_rim":
                    seam_ring(o, 28, 6)
                if nm == "basket_tall_foot":
                    seam_ring(o, 22, 4)
                if nm.startswith("basket_tall_loop"):
                    seam_ring(o, 12, 4)
                translate(o, x)
                o["asset"] = a
                lows.append(o)
            hb = tall_high()
            translate(hb, x)
            highs.append(hb)
            continue
        for spec, (px, py) in GROUPS[a]:
            parts = build_pot(spec)
            for o in parts:
                nm = o.get("part", o.name)
                kind = KIND_BODY if nm == spec.id else KIND_ROPE if "_rope" in nm else KIND_FRUIT if "_fruit" in nm else KIND_MOUND if "_soil" in nm else KIND_HANDLE
                # (handles have their own metre UVs: their "around the pot" is nonsense, but kind tells the painter)
                tag_layers(o, pid, kind)
                translate(o, x + px)
                v = shapes.verts_of(o)
                v[:, 1] += py
                shapes.set_verts(o, v)
                o["asset"] = a
                lows.append(o)
            hi = high_poly_of(spec)
            translate(hi, x + px)
            v = shapes.verts_of(hi)
            v[:, 1] += py
            shapes.set_verts(hi, v)
            highs.append(hi)
            pots.append((spec, x + px, pid))
            pid += 1
    # the "asset" tag per face survives the join as an attribute
    for o in lows:
        me = o.data
        k = ALL.index(o["asset"])
        at = me.attributes.new("asset_id", "INT", "FACE")
        at.data.foreach_set("value", np.full(len(me.polygons), k, np.int32))
        if "chipped" not in me.attributes:
            me.attributes.new("chipped", "FLOAT", "FACE")
    part_names = []
    for o in lows:
        me = o.data
        part_names.append(o.get("part", o.name))
        at = me.attributes.new("part_id", "INT", "FACE")
        at.data.foreach_set("value", np.full(len(me.polygons), len(part_names) - 1, np.int32))
    low = shapes.join(lows, "page")
    shapes.triangulate(low)
    shapes.smooth_shade(low, 58.0)
    print("page uv:", unwrap_page(low))
    for k, (tot, bad) in sorted(uv_debug(low).items()):
        print(f"  uv {part_names[k]}: {tot} tris, {bad} unsolved")
    if "uv-only" in ARGS:
        return
    print(f"low {shapes.tri_count(low)} tris, high {sum(shapes.tri_count(h) for h in highs)} tris, {time.time() - t0:.0f} s")
    maps_dir = os.path.join(OUT, "maps")
    os.makedirs(maps_dir, exist_ok=True)
    # AO reach: pots are small
    sc = bpy.context.scene
    sc.world = sc.world or bpy.data.worlds.new("_w")
    sc.world.light_settings.distance = 0.45
    baked = bake.bake_maps(low, highs, PAGE, ("normal", "ao", "curvature"), maps_dir, "page", ao_samples=64, extrusion=0.016, ray=0.05, margin=8)
    baked["nobj"] = bake.bake_one(low, highs, "NORMAL", PAGE, 1, 0.016, 0.05, 8, normal_space="OBJECT")[..., :3]
    # strand colours from the basket's high poly
    em = bake.emit_attribute_material("paint")
    baked["paint"] = bake.bake_one(low, highs, "EMIT", PAGE, 1, 0.016, 0.05, 8, high_materials=em)
    bpy.data.materials.remove(em)
    baked["chipped"] = bake.attr_mask(low, "chipped", PAGE, margin=8, blur=1.2)
    print(f"bakes {time.time() - t0:.0f} s")
    alb, nor, orm = paint_page(low, pots, baked, maps_dir)
    low.data.materials.clear()
    for m in [m for m in bpy.data.materials if m.name.startswith(SLOT)]:
        m.name = "_old_" + m.name
    mat = export.pbr_material(SLOT, alb, nor, orm)
    low.data.materials.append(mat)
    for h in highs:
        shapes.remove(h)
    # split back into assets, in their own frames
    uv.drop_layer(low, "met")
    uv.drop_layer(low, "zp")
    uv.drop_layer(low, "xy")
    asset_obs = {}
    for k, a in enumerate(ALL):
        ob = shapes.duplicate(low, a)
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        la = bm.faces.layers.int.get("asset_id")
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f[la] != k], context="FACES")
        bm.to_mesh(ob.data)
        bm.free()
        ob.data.update()
        translate(ob, -offsets[a])
        for nm in ("asset_id", "chipped"):
            if nm in ob.data.attributes:
                ob.data.attributes.remove(ob.data.attributes[nm])
        asset_obs[a] = ob
    shapes.remove(low)
    meta = {}
    glb_dir = os.path.join(OUT, "glb")
    os.makedirs(glb_dir, exist_ok=True)
    install = "no-install" not in ARGS
    if install:
        export.texture_import_settings(os.path.join(TEX_OUT, "pa_flowers.png"))
        shutil_copy(alb, os.path.join(TEX_OUT, "pa_pottery.png"))
        shutil_copy(nor, os.path.join(TEX_OUT, "pa_pottery_n.png"))
        shutil_copy(orm, os.path.join(TEX_OUT, "pa_pottery_orm.png"))
        export.texture_import_settings(os.path.join(TEX_OUT, "pa_pottery.png"))
        export.texture_import_settings(os.path.join(TEX_OUT, "pa_pottery_n.png"), normal=True)
        export.texture_import_settings(os.path.join(TEX_OUT, "pa_pottery_orm.png"))
    OLD_META = {"jar": {"radius": 0.3}, "pot_tall": {"radius": 0.45}, "pots_a": {"radius": 0.618, "footprint": 0.95}, "basket": {"radius": 0.35}, "pots_b": {"radius": 0.625, "footprint": 1.05}, "pots_c": {"radius": 0.607, "footprint": 1.0}, "jar_small": {"radius": 0.22}, "basket_tall": {"radius": 0.3}, "planter": {"radius": 0.38}}
    FAR_TRIS = {"jar": 320, "pot_tall": 320, "pots_a": 420, "pots_b": 420, "pots_c": 420, "jar_small": 240, "basket": 260, "basket_tall": 300, "planter": 200}
    for a, ob in asset_obs.items():
        print(a, "check:", export.check_asset(ob, a))
        if "sheets" in ARGS:
            c = CONCEPTS.get(a)
            lows_hidden = [o for k, o in asset_obs.items() if k != a]
            for o in lows_hidden:
                o.hide_render = True
                o.hide_viewport = True
            numbers = rig.critique_sheet([ob], os.path.join(OUT, f"{a}_sheet.png"), a.upper(), c if c and os.path.exists(c) else None, builder=None, rubric=rubric())
            rig.render_view([ob], os.path.join(OUT, f"{a}_view.png"), az=35, el=22)
            rig.render_view([ob], os.path.join(OUT, f"{a}_view2.png"), az=120, el=14)
            for o in lows_hidden:
                o.hide_render = False
                o.hide_viewport = False
            results.setdefault("sheets", {})[a] = {"iou": numbers.get("concept", {}), "value": numbers.get("value", {})}
    for a, ob in asset_obs.items():
        pieces = [ob, export.contact_card(contact_spots(a))]
        if a == "basket":
            # (wave 2: gathered in clumps, leaves over the rim, not heap()'s dome)
            pieces.append(pa_common.armful((0.0, 0.0, 0.0), 0.26, 0.2, n_green=11, n_flower=30, name="basket_cards", height=(0.22, 0.32), kinds=("pink", "pink", "gold", "pink"), clusters=4, trail=5, bloom_elev=(30.0, 64.0), green_p=0.04))  # (wave 2b: blooms lean out to face the plaza camera, a gold clump for contrast, fewer green stand-ins)
        if a == "planter":
            pieces.append(pa_common.armful((0.0, 0.0, 0.0), 0.25, 0.3, n_green=14, n_flower=10, seed=11, name="planter_cards", height=(0.2, 0.32), kinds=("white", "gold", "pink"), clusters=3, trail=4))
        out_dir = MODELS if install else glb_dir
        far = export.make_far(ob, FAR_TRIS[a], "far_src")
        m = export.kit_piece(pieces, a, out_dir)
        m.update(OLD_META[a])
        meta[a] = m
        far_cards = []
        if a == "basket":
            far_cards = [pa_common.heap((0.0, 0.0, 0.0), 0.26, 0.2, n_green=3, n_flower=8, name="basket_far_cards", height=(0.28, 0.36), kinds=("pink",) * 8 + ("gold", "white"))]
        elif a == "planter":
            far_cards = [pa_common.heap((0.0, 0.0, 0.0), 0.25, 0.3, n_green=5, n_flower=3, seed=11, name="planter_far_cards", height=(0.28, 0.38), kinds=("white", "white", "gold"))]
        # (wave 2: the far meshes carry the contact ring too, as pa_wood's do: without it a far pot stood on the grass)
        meta[a + "_far"] = export.kit_piece([far, export.contact_card(contact_spots(a))] + far_cards, a + "_far", out_dir)
        print(a, m, meta[a + "_far"])
    if install:
        export.write_kit_meta(meta, MODELS)
    results["meta"] = meta
    results["seconds"] = round(time.time() - t0, 1)
    with open(os.path.join(OUT, "summary.json"), "w", newline="\n") as f:
        json.dump(results, f, indent=1, default=str)
    print(f"done in {time.time() - t0:.0f} s")


def shutil_copy(a, b):
    import shutil
    shutil.copyfile(a, b)


if __name__ == "__main__":
    main()
