#!/usr/bin/env python3
"""Install the Milestone 6 magic art (art/inbox/magic6_*) into the game.

    .venv/bin/python art/tools/magic6_assets.py
    cd game && godot --headless --import

- Totem and action icons (magic6_icons/icon_*.png): cut to a clean disc like the spell icons
  (spell_ui_assets.icons), 384x384, into game/assets/ui/spells/.
- Ground decals painted white on black (magic6_fx/*.png): brightness on exact black, into
  game/assets/fx/magic/ (the cast glyph under Liora, the cracks of uplift and the waking volcano).
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops

sys.path.insert(0, str(Path(__file__).resolve().parent))
import fx_assets  # noqa: E402
import spell_ui_assets as sui  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art/inbox"
ICONS = {"totem_prayer": "icon_totem_prayer.png", "totem_build": "icon_totem_build.png",
         "call_prayer": "icon_call_prayer.png"}
DECALS = {"glyph_cast.png": ("magic6_fx/glyph_cast.png", 1024), "ground_cracks.png": ("magic6_fx/ground_cracks.png", 1024)}
FX_OUT = ROOT / "game/assets/fx/magic"


def icons() -> None:
    for name, src in ICONS.items():
        path = INBOX / "magic6_icons" / src
        if not path.exists():
            print(f"skip {name}: {src} missing")
            continue
        im = sui.rgba(path)
        cx, cy, r = sui.disc_center(np.asarray(im.getchannel("A")))
        disc = sui.square_around(im, cx, cy, r - 3)
        disc = sui.fit(disc, (384, 384))
        disc.putalpha(sui.circle_mask(384))
        sui.save(disc, f"{name}.png")


def decals() -> None:
    FX_OUT.mkdir(parents=True, exist_ok=True)
    for name, (src, size) in DECALS.items():
        path = INBOX / src
        if not path.exists():
            print(f"skip {name}: {src} missing")
            continue
        im = fx_assets.clean_black(Image.open(path).convert("RGB"), 10)
        r, g, b = im.split()
        lum = ImageChops.lighter(ImageChops.lighter(r, g), b).resize((size, size), Image.LANCZOS)
        out = FX_OUT / name
        lum.save(out, optimize=True)
        imp = out.with_suffix(".png.import")
        if not imp.exists():
            imp.write_text(fx_assets.IMPORT.replace("res://assets/fx/{name}", "res://assets/fx/magic/{name}").format(name=name))
        print(f"game/assets/fx/magic/{name}: {lum.size}")


if __name__ == "__main__":
    icons()
    decals()
