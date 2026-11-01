# /// script
# dependencies = ["pillow", "numpy"]
# ///
"""Turns the GPT-image village textures in art/inbox/village_tex/ into game textures in
game/assets/textures/village/ (reusing art/tools/veg_process.py's helpers):

  tiles: resized to 1024, wrap seams hidden, plus a normal map from luminance (<name>_n.png)
  banners, flames: resized only (atlases, not tiles)
  crops: alpha cutout atlas, colour bled under the alpha
  totem: 512 x 1024, the left and right edges cross-faded so it wraps around a log
  round (art/inbox/village_plaza/): the plaza and the shrine floor, unique top-down discs, resized
      plus a normal map

uv run art/tools/village_textures.py [name ...]
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import veg_process as vp  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "art" / "inbox" / "village_tex"
OUT = ROOT / "game" / "assets" / "textures" / "village"

# name: normal strength (None = no normal map)
TILES = {
    "village_living_roof": 3.0,
    "village_wattle": 5.0,
    "village_daub": 3.0,
    "village_thatch": 4.0,
    "village_wood_carved": 5.0,
    "village_earth_path": 2.5,
    "village_tilled": 3.5,
    "village_stone": 4.0,
    "village_carved_stone": 5.0,
    "village_cloth": None,
}
PLAIN = ["village_banners", "village_flames"]
SRC_ROUND = ROOT / "art" / "inbox" / "village_plaza"
ROUND = {"village_plaza": 2.5, "village_shrine_floor": 3.0}


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    want = set(sys.argv[1:])

    def wanted(n):
        return (SRC / f"{n}.png").exists() and (not want or n in want)

    for name, strength in TILES.items():
        if not wanted(name):
            continue
        rgb = vp.seam_fix(vp.load(SRC / f"{name}.png")[..., :3].copy())
        vp.save(rgb, OUT / f"{name}.png")
        if strength:
            vp.save(vp.normal_map(rgb, strength), OUT / f"{name}_n.png")
        print(f"{name}: tile" + (" + normal" if strength else ""))
    for name in PLAIN:
        if wanted(name):
            vp.save(vp.load(SRC / f"{name}.png")[..., :3], OUT / f"{name}.png")
            print(f"{name}: resized")
    for name, strength in ROUND.items():
        if (SRC_ROUND / f"{name}.png").exists() and (not want or name in want):
            img = Image.open(SRC_ROUND / f"{name}.png").convert("RGB").resize((1024, 1024), Image.LANCZOS)
            rgb = np.asarray(img, dtype=np.float32) / 255.0
            vp.save(rgb, OUT / f"{name}.png")
            vp.save(vp.normal_map(rgb, strength), OUT / f"{name}_n.png")
            print(f"{name}: round + normal")
    if wanted("village_crops"):
        rgba = vp.load(SRC / "village_crops.png")
        if rgba[..., 3].min() > 0.99:
            rgba = vp.chroma_key(rgba, (255, 0, 255))
        rgba = vp.bleed(rgba)
        vp.save(rgba, OUT / "village_crops.png")
        print(f"village_crops: coverage {(rgba[..., 3] > 0.5).mean():.2f}")
    if wanted("village_totem"):
        img = Image.open(SRC / "village_totem.png").convert("RGB").resize((512, 1024), Image.LANCZOS)
        a = np.asarray(img, dtype=np.float32) / 255.0
        band = 28
        rolled = np.roll(a, 256, 1)  # the wrap seam now runs down the middle
        left = rolled[:, 256 - band:256]
        right = rolled[:, 256:256 + band]
        mean = (left[:, ::-1] + right) * 0.5  # mirror-blend toward the seam
        w = np.linspace(0, 1, band)[None, :, None] ** 1.5
        rolled[:, 256:256 + band] = right * w + mean * (1 - w)
        rolled[:, 256 - band:256] = left * w[:, ::-1] + mean[:, ::-1] * (1 - w[:, ::-1])
        a = np.roll(rolled, -256, 1)
        vp.save(a, OUT / "village_totem.png")
        n = vp.normal_map(np.asarray(Image.fromarray((a * 255).astype(np.uint8)).resize((1024, 1024)), dtype=np.float32) / 255.0, 5.0)
        vp.save(np.asarray(Image.fromarray((n * 255).astype(np.uint8)).resize((512, 1024), Image.LANCZOS), dtype=np.float32) / 255.0,
                OUT / "village_totem_n.png")
        print("village_totem: wrapped + normal")


if __name__ == "__main__":
    main()
