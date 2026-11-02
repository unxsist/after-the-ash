#!/usr/bin/env python3
"""Install the Milestone 7 spell art (art/inbox/spells7_*) into the game.

    .venv/bin/python art/tools/spells7_assets.py
    cd game && godot --headless --import

- The Wetland and Rootbind medallions (spells7_icons/icon_*.png): cut to a clean disc like the other spell
  icons (spell_ui_assets.icons), 384x384, into game/assets/ui/spells/.
- Ground decals painted white on black (spells7_fx/*.png): brightness on exact black, into
  game/assets/fx/magic/ (the glowing roots of Rootbind), like magic6_assets.decals().
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import magic6_assets as m6  # noqa: E402
import numpy as np  # noqa: E402
import spell_ui_assets as sui  # noqa: E402

ICONS = {"wetland": "spells7_icons/icon_wetland.png", "rootbind": "spells7_icons/icon_rootbind.png"}
m6.DECALS = {"ground_roots.png": ("spells7_fx/ground_roots.png", 1024)}


def icons() -> None:
    for name, src in ICONS.items():
        path = m6.INBOX / src
        if not path.exists():
            print(f"skip {name}: {src} missing")
            continue
        im = sui.rgba(path)
        cx, cy, r = sui.disc_center(np.asarray(im.getchannel("A")))
        disc = sui.fit(sui.square_around(im, cx, cy, r - 3), (384, 384))
        disc.putalpha(sui.circle_mask(384))
        sui.save(disc, f"{name}.png")


if __name__ == "__main__":
    icons()
    m6.decals()
