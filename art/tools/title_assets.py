#!/usr/bin/env python3
"""Install the GPT-image title-screen kits (art/inbox/title_*) into the game.

    .venv/bin/python art/tools/title_assets.py

Trims transparent margins, scales each piece to its in-game size and writes it to
game/assets/ui/title/ (UI pieces), game/assets/ui/fx/ (additive effect sprites on black) and the project
icon (game/icon.png).
"""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art/inbox"
UI = ROOT / "game/assets/ui/title"
FX = ROOT / "game/assets/ui/fx"

# name: (source, target size (w, h) or max side, trim alpha?)
PIECES = {
    UI / "menu_vine.png": ("title_menu_kit/menu_vine.png", 768, True),
    UI / "menu_bud.png": ("title_menu_kit/menu_bud.png", 192, True),
    UI / "menu_glow.png": ("title_menu_kit/menu_glow.png", (768, 128), False),
    UI / "divider.png": ("title_menu_kit/divider.png", (1024, 128), False),
    UI / "cursor.png": ("title_menu_kit/cursor.png", 44, True),
    UI / "panel.png": ("title_settings_kit/panel.png", (512, 512), False),
    UI / "slider_track.png": ("title_settings_kit/slider_track.png", (512, 48), False),
    UI / "slider_fill.png": ("title_settings_kit/slider_fill.png", (512, 48), False),
    UI / "slider_knob.png": ("title_settings_kit/slider_knob.png", 56, True),
    UI / "hint_ribbon.png": ("title_settings_kit/hint_ribbon.png", (1024, 170), False),
    FX / "sun_flare.png": ("title_fx_kit/sun_flare.png", (1024, 1024), False),
    FX / "embers.png": ("title_fx_kit/embers.png", (512, 512), False),
    FX / "ash_flakes.png": ("title_fx_kit/ash_flakes.png", (512, 512), False),
    FX / "soft_glow.png": ("title_fx_kit/soft_glow.png", (256, 256), False),
    ROOT / "game/icon.png": ("title_menu_kit/app_icon.png", (512, 512), False),
}


def fit(im: Image.Image, size) -> Image.Image:
    if isinstance(size, tuple):
        return im.resize(size, Image.LANCZOS)
    s = size / max(im.size)
    return im.resize((max(1, round(im.width * s)), max(1, round(im.height * s))), Image.LANCZOS)


def trim(im: Image.Image, pad: int = 4) -> Image.Image:
    box = im.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
    if not box:
        return im
    l, t, r, b = box
    return im.crop((max(l - pad, 0), max(t - pad, 0), min(r + pad, im.width), min(b + pad, im.height)))


def main() -> None:
    UI.mkdir(parents=True, exist_ok=True)
    FX.mkdir(parents=True, exist_ok=True)
    for out, (src, size, do_trim) in PIECES.items():
        im = Image.open(INBOX / src)
        im = im.convert("RGBA") if im.mode in ("RGBA", "LA", "P") else im.convert("RGB")
        if do_trim and im.mode == "RGBA":
            im = trim(im)
        fit(im, size).save(out, optimize=True)
        print(f"{out.relative_to(ROOT)}: {fit(im, size).size}")
    # Both toggle states share one crop box so the ember sits exactly inside the socket.
    off = Image.open(INBOX / "title_settings_kit/toggle_off.png").convert("RGBA")
    on = Image.open(INBOX / "title_settings_kit/toggle_on.png").convert("RGBA")
    box = off.getchannel("A").getbbox()
    bon = on.getchannel("A").getbbox()
    box = (min(box[0], bon[0]), min(box[1], bon[1]), max(box[2], bon[2]), max(box[3], bon[3]))
    for name, im in (("toggle_off.png", off), ("toggle_on.png", on)):
        fit(im.crop(box), 72).save(UI / name, optimize=True)
        print(f"game/assets/ui/title/{name}")


if __name__ == "__main__":
    main()
