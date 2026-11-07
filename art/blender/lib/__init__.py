"""Shared helpers for the premium asset pass: see README.md next to this file.

Scripts add art/blender to sys.path and import the modules they need:

    import os, sys
    sys.path.insert(0, r"<repo>/art/blender")   # or relative to __file__
    from lib import compat, shapes, sdf, report, rig, bake, uv, export, img

Nothing is imported here on purpose: `lib.img` must stay usable without pulling in the mesh code.
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ART_BLENDER = os.path.dirname(HERE)
ROOT = os.path.abspath(os.path.join(ART_BLENDER, "..", ".."))
GAME = os.path.join(ROOT, "game")
MODELS = os.path.join(GAME, "assets", "models")
TEXTURES = os.path.join(GAME, "assets", "textures")
BUILD = os.path.join(ROOT, "build")


def reset():
    """An empty scene: the first line of every generator script."""
    import bpy
    bpy.ops.wm.read_factory_settings(use_empty=True)
