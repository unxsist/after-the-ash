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
  v2 (art/inbox/village_v2_tex/, village v2): the meadow, thatch rim, reed mat and canopy tiles; the
      painted daub (seamless left-right only, squashed to 1024 square: the huts' UVs span it), the
      stone-edged lane (seamless top-bottom only), the pottery and carved-trim atlases (four strips,
      each seamless left-right), and the herb and wildflower card atlases (keyed off magenta)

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


SRC2 = ROOT / "art" / "inbox" / "village_v2_tex"
# name: (normal strength or None, wrap: "both" | "x" | "y" | "rows")
V2 = {
    "village_meadow": (2.5, "both"),
    "village_thatch_rim": (4.5, "both"),
    "village_reed_mat": (3.0, "both"),
    "village_canopy": (None, "both"),
    "village_daub_painted": (2.5, "x"),
    "village_path_edged": (2.5, "y"),
    "village_pottery": (1.5, "rows"),
    "village_carved_trim": (5.0, "rows"),
}
CARDS = ["village_herbs", "village_wildflowers"]


def seam_axis(rgb, axis, band=40, lo=0, hi=None):
    """Hides the wrap seam along one axis (1 = left-right, 0 = top-bottom) inside rows/cols lo..hi of
    the other axis: the image is rolled so the seam crosses the middle, then covered with a feathered
    strip copied from the continuous interior."""
    n = rgb.shape[axis]
    hi = rgb.shape[1 - axis] if hi is None else hi
    sub = rgb[lo:hi] if axis == 1 else rgb[:, lo:hi]
    sub = np.roll(sub, n // 2, axis)
    t = np.linspace(-1, 1, 2 * band)
    f = np.clip((1 - np.abs(t)) * 2.2, 0, 1)
    f = f * f * (3 - 2 * f)
    c = n // 2
    best, best_err = None, 1e9
    for off in range(band * 2, n - band * 2, 17):
        if abs(off - c) < band * 3:
            continue
        a = np.take(sub, range(off - band, off + band), axis=axis)
        b = np.take(sub, range(c - band, c + band), axis=axis)
        err = np.abs(a - b).mean()
        if err < best_err:
            best, best_err = off, err
    src = np.take(sub, range(best - band, best + band), axis=axis)
    shape = [1, 1, 1]
    shape[axis] = 2 * band
    ff = f.reshape(shape)
    sl = [slice(None)] * 3
    sl[axis] = slice(c - band, c + band)
    sub[tuple(sl)] = sub[tuple(sl)] * (1 - ff) + src * ff
    sub = np.roll(sub, -(n // 2), axis)
    if axis == 1:
        rgb[lo:hi] = sub
    else:
        rgb[:, lo:hi] = sub
    return rgb


def v2() -> None:
    want = set(sys.argv[1:])
    for name, (strength, wrap) in V2.items():
        path = SRC2 / f"{name}.png"
        if not path.exists() or (want and name not in want):
            continue
        img = Image.open(path).convert("RGB").resize((1024, 1024), Image.LANCZOS)
        rgb = np.asarray(img, dtype=np.float32) / 255.0
        rgb = rgb.copy()
        if wrap == "both":
            rgb = vp.seam_fix(rgb)
        elif wrap == "x":
            rgb = seam_axis(rgb, 1, 48)
        elif wrap == "y":
            rgb = seam_axis(rgb, 0, 48)
        else:
            for r in range(4):
                rgb = seam_axis(rgb, 1, 36, r * 256, (r + 1) * 256)
        vp.save(rgb, OUT / f"{name}.png")
        if strength:
            vp.save(vp.normal_map(rgb, strength), OUT / f"{name}_n.png")
        print(f"{name}: {wrap}" + (" + normal" if strength else ""))
    for name in CARDS:
        path = SRC2 / f"{name}.png"
        if not path.exists() or (want and name not in want):
            continue
        rgba = vp.load(path)
        if rgba[..., 3].min() > 0.99:
            rgba = vp.chroma_key(rgba, (255, 0, 255))
        if name == "village_wildflowers":
            rgba = straw_heads(rgba)
        rgba = vp.bleed(rgba)
        vp.save(rgba, OUT / f"{name}.png")
        print(f"{name}: cards, coverage {(rgba[..., 3] > 0.5).mean():.2f}")


def straw_heads(rgba):
    """The wildflower atlas came back with pink seed heads on its tall grass (and a magenta cast on the
    stems after keying): shift pink and magenta hues to ripe straw gold in the grass, daisy and buttercup
    cells; the lupins (bottom right) keep their violet."""
    out = rgba.copy()
    n = rgba.shape[0] // 2
    rgb = rgba[..., :3]
    mx = rgb.max(-1)
    mn = rgb.min(-1)
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    # pink / mauve / magenta: red well above green, green no higher than blue (gold has green >> blue)
    pink = np.clip((r - g) * 3.0, 0, 1) * np.clip(1.0 - (g - b) * 7.0, 0, 1)
    val = mx
    gold = np.dstack([val * 0.84, val * 0.76, val * 0.38])  # ripe yellow-ochre, not pale straw (bright from above)
    mask = np.ones(rgba.shape[:2], bool)
    mask[n:, n:] = False  # the lupins
    w = (pink * mask)[..., None]
    out[..., :3] = rgb * (1 - w) + gold * w
    return out


if __name__ == "__main__":
    main()
    v2()
