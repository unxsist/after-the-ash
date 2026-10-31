#!/usr/bin/env python3
"""Prepare the GPT-image space backdrops (art/inbox/space/) for the sky shader.

    .venv/bin/python art/tools/space_tools.py

- galaxy_band: made horizontally seamless (the right edge crossfades into a shifted copy) and darkened
  to pure black outside the band.
- nebula_*: near-black floor removed and a radial falloff applied so no square edge can show.
Outputs go to game/assets/textures/sky/.
"""
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "art/inbox/space"
OUT = ROOT / "game/assets/textures/sky"


def load(name: str) -> np.ndarray:
    return np.asarray(Image.open(SRC / name).convert("RGB"), dtype=np.float32) / 255.0


def save(a: np.ndarray, name: str) -> None:
    Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8)).save(OUT / name, optimize=True)
    print("wrote", (OUT / name).relative_to(ROOT))


def seamless_x(a: np.ndarray, frac: float = 0.22) -> np.ndarray:
    h, w, _ = a.shape
    n = int(w * frac)
    # The last n columns fade into the first n columns, then drop the overlap.
    t = np.linspace(0.0, 1.0, n)[None, :, None]
    t = t * t * (3 - 2 * t)
    out = a[:, : w - n].copy()
    out[:, :n] = a[:, w - n :] * (1 - t) + a[:, :n] * t
    return out


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    g = load("galaxy_band.png")
    g = np.clip(g - 0.012, 0, 1) / 0.988
    h = g.shape[0]
    y = np.linspace(-1, 1, h)[:, None, None]
    g *= np.clip(1.0 - (np.abs(y) - 0.55) / 0.35, 0, 1)  # pure black near the top and bottom
    save(seamless_x(g), "galaxy_band.png")
    for name in ("nebula_violet.png", "nebula_teal.png", "nebula_ember.png"):
        a = load(name)
        a = np.clip(a - 0.02, 0, 1) / 0.98
        hh, ww, _ = a.shape
        yy, xx = np.mgrid[-1 : 1 : hh * 1j, -1 : 1 : ww * 1j]
        r = np.sqrt(xx * xx + yy * yy)
        a *= np.clip((0.98 - r) / 0.3, 0, 1)[:, :, None]
        save(a, name)


if __name__ == "__main__":
    main()
