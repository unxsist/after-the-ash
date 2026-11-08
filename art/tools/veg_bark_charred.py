"""The charred bark of the ash land's dead trees (vegetation rollout, wave 2), from the relay's vegetation_r2_bark_charred, under Blender's Python:

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\tools\\veg_bark_charred.py

asset_textures' swatch recipe (delight, heal, delight), except the height: the ash lies in the cracks, so the cracks are the LIGHT texels
and luminance-as-height would raise them. The height is taken from the inverted luminance instead. Writes bark_charred2.png and _n.png.
Only cleans up the generated image and derives maps from it.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "blender"))

import asset_textures as at  # noqa: E402
from lib import export, img  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "art", "inbox", "vegetation_r2_bark_charred", "vegetation_r2_bark_charred.png")
OUT = os.path.join(ROOT, "game", "assets", "textures", "vegetation", "bark_charred2")

a, _n, _r, _h, info = at.process_swatch(img.load(SRC)[..., :3], 0.7, size=1024, normal=1.0)
h = at.height_from_luma(1.0 - a)
n = at.normal_from_height(h, 0.9)
img.save(OUT + ".png", a)
img.save(OUT + "_n.png", n)
export.texture_import_settings(OUT + ".png", normal=False)
export.texture_import_settings(OUT + "_n.png", normal=True)
print("bark_charred2:", info["seam_after"], info["albedo"], "normal mean", n.reshape(-1, 3).mean(0).round(3).tolist())
