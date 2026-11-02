#!/usr/bin/env python3
"""Install the people part's HUD icons (art/inbox/people_icons, GPT image from
 into game/assets/ui/hud/need_*.png, sized like the other HUD icons.

    .venv/bin/python art/tools/people_assets.py
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from hud_assets import HUD, INBOX, fit, rgba, save, square, trim  # noqa: E402

NAMES = ["water", "food", "home", "mood"]


def main() -> None:
    src = INBOX / "people_icons"
    for name in NAMES:
        p = src / f"need_{name}.png"
        if p.exists():
            save(fit(square(trim(rgba(p))), 96), HUD / f"need_{name}.png")
            print("need_%s.png" % name)


if __name__ == "__main__":
    main()
