#!/usr/bin/env python3
"""Install the GPT-image menu kits (art/inbox/menu_*) into the game.

    .venv/bin/python art/tools/menu_assets.py

Writes game/assets/ui/menus/: the loading illustrations (graded for legibility, 1920x1080 JPG), the boot
splash, the progress vine, the pause/settings panels (glass made translucent), tabs, plaques, arrows,
control glyphs and the mission-complete emblem and icons. Pieces are trimmed of empty margins (except
where the code relies on the canvas geometry: the panels and the vine) and scaled to about twice their
on-screen size at 1080p, so they stay crisp on Retina screens.
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art/inbox"
OUT = ROOT / "game/assets/ui/menus"

# name: (source, target size (w, h) or max side, trim alpha?)
PIECES = {
    "leaf_pair.png": ("menu_loading_kit/leaf_pair.png", 112, True),
    "ember_tip.png": ("menu_loading_kit/ember_tip.png", 96, True),
    "bloom.png": ("menu_loading_kit/bloom.png", 200, True),
    "tab_mark.png": ("menu_panel_kit/tab_mark.png", 512, True),
    "tab_sep.png": ("menu_panel_kit/tab_sep.png", 72, True),
    "arrow_left.png": ("menu_panel_kit/arrow_left.png", 96, True),
    "arrow_right.png": ("menu_panel_kit/arrow_right.png", 96, True),
    "plaque.png": ("menu_panel_kit/plaque.png", (600, 150), False),
    "plaque_hover.png": ("menu_panel_kit/plaque_hover.png", (600, 150), False),
    "entry_divider.png": ("menu_panel_kit/entry_divider.png", 800, True),
    "mouse_left.png": ("menu_glyph_kit/mouse_left.png", 128, True),
    "mouse_right.png": ("menu_glyph_kit/mouse_right.png", 128, True),
    "mouse_drag.png": ("menu_glyph_kit/mouse_drag.png", 160, True),
    "mouse_wheel.png": ("menu_glyph_kit/mouse_wheel.png", 128, True),
    "key_cap.png": ("menu_glyph_kit/key_cap.png", 112, True),
    "key_cap_wide.png": ("menu_glyph_kit/key_cap_wide.png", 200, True),
    "emblem.png": ("menu_glyph_kit/emblem.png", 768, True),
    "stat_time.png": ("menu_glyph_kit/stat_time.png", 96, True),
    "stat_life.png": ("menu_glyph_kit/stat_life.png", 96, True),
    "stat_people.png": ("menu_glyph_kit/stat_people.png", 96, True),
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


def translucent_glass(im: Image.Image, alpha: float) -> Image.Image:
    """The panels' night-blue glass came out opaque: let the blurred world show through a little."""
    a = np.asarray(im.convert("RGBA")).astype(np.float32) / 255.0
    lum = a[..., :3] @ np.array([0.3, 0.59, 0.11], np.float32)
    glass = (lum < 0.3) & (a[..., 2] >= a[..., 0]) & (a[..., 3] > 0.85)
    m = Image.fromarray((glass * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.5))
    k = np.asarray(m).astype(np.float32) / 255.0
    a[..., 3] *= 1.0 - k * (1.0 - alpha)
    return Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA")


def graded_art(src: Path, logo_shade: float) -> Image.Image:
    """Cover-crops a loading painting to 1920x1080 and darkens it where text sits: the bottom band
    (stage, vine, lore) and softly behind the logo in the upper left."""
    im = Image.open(src).convert("RGB")
    s = max(1920 / im.width, 1080 / im.height)
    im = im.resize((round(im.width * s), round(im.height * s)), Image.LANCZOS)
    l = (im.width - 1920) // 2
    t = (im.height - 1080) // 2
    im = im.crop((l, t, l + 1920, t + 1080))
    a = np.asarray(im).astype(np.float32) / 255.0
    y = np.linspace(0, 1, 1080, dtype=np.float32)[:, None]
    x = np.linspace(0, 1, 1920, dtype=np.float32)[None, :]
    bottom = np.clip((y - 0.62) / 0.38, 0, 1) ** 1.4 * 0.72
    d = np.sqrt(((x - 0.16) / 0.5) ** 2 + ((y - 0.1) / 0.36) ** 2)
    logo = np.clip(1.0 - d, 0, 1) ** 2.0 * logo_shade
    vig = np.clip((np.sqrt((x - 0.5) ** 2 * 1.0 + (y - 0.5) ** 2 * 1.6) - 0.45) / 0.5, 0, 1) * 0.35
    shade = 1.0 - np.clip(bottom + logo + vig, 0, 0.85)
    # Darken toward a deep night blue rather than grey.
    night = np.array([0.02, 0.03, 0.06], np.float32)
    a = a * shade[..., None] + night * (1.0 - shade[..., None]) * 0.6
    return Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (src, size, do_trim) in PIECES.items():
        path = INBOX / src
        if not path.exists():
            print(f"missing {src}, skipped")
            continue
        im = Image.open(path).convert("RGBA")
        if do_trim:
            im = trim(im)
        im = fit(im, size)
        im.save(OUT / name, optimize=True)
        print(f"{name}: {im.size}")

    # Panels keep their canvas (the code lays out against the glass inside it).
    for name, size in (("panel_tall.png", (1024, 1536)), ("panel_wide.png", (1536, 1024))):
        im = translucent_glass(Image.open(INBOX / "menu_panel_kit" / name), 0.86)
        im.resize(size, Image.LANCZOS).save(OUT / name, optimize=True)
        print(f"{name}: {size}")

    # The vine keeps its full width (the stem's ends are fractions of it); only empty rows are cut.
    vine_src = INBOX / "menu_loading_kit/vine_track_v2.png"
    if not vine_src.exists():
        vine_src = INBOX / "menu_loading_kit/vine_track.png"
    vine = Image.open(vine_src).convert("RGBA")
    box = vine.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
    cy = vine.height // 2
    half = max(cy - box[1], box[3] - cy) + 4
    vine = vine.crop((0, max(cy - half, 0), vine.width, min(cy + half, vine.height)))
    vine = vine.resize((1800, round(vine.height * 1800 / vine.width)), Image.LANCZOS)
    vine.save(OUT / "vine_track.png", optimize=True)
    print(f"vine_track.png: {vine.size} from {vine_src.name}")

    # Slider strips: cut to a 16 px band around each one's own centre line, so the groove and the fill
    # share one geometry when the slider draws both at the same height.
    for name in ("slider_track", "slider_fill"):
        im = Image.open(INBOX / f"menu_slider_kit/{name}.png").convert("RGBA")
        l, t, r, b = im.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
        cy = (t + b) // 2
        if name == "slider_fill":
            # The painted fill is a hairline: thicken it and let it glow like the mockup's ember line.
            im = im.crop((l, cy - 5, r, cy + 5)).resize((1024, 16), Image.LANCZOS)
            a = np.asarray(im).astype(np.float32) / 255.0
            a[..., :3] = np.clip(a[..., :3] * np.array([1.3, 1.18, 1.0], np.float32) + 0.04, 0, 1)
            a[..., 3] = np.clip(a[..., 3] * 1.25, 0, 1)
            im = Image.fromarray((a * 255 + 0.5).astype(np.uint8), "RGBA")
        else:
            im = im.crop((l, cy - 8, r, cy + 8)).resize((1024, 16), Image.LANCZOS)
            a = np.asarray(im).astype(np.float32) / 255.0
            a[..., 3] = np.clip(a[..., 3] * 1.5, 0, 1)
            im = Image.fromarray((a * 255 + 0.5).astype(np.uint8), "RGBA")
        im.save(OUT / f"{name}.png", optimize=True)
        print(f"{name}.png: {im.size}")

    # The mission-complete light: softened so its wisps read as morning mist rather than flame.
    mist = Image.open(INBOX / "menu_complete_mist/complete_mist.png").convert("RGBA")
    mist = mist.resize((768, 1152), Image.LANCZOS).filter(ImageFilter.GaussianBlur(7))
    mist.save(OUT / "complete_mist.png", optimize=True)
    print("complete_mist.png: (768, 1152)")

    for name, shade in (("ridge", 0.3), ("planet", 0.15)):
        src = INBOX / f"menu_loading_art/loading_{name}_v2.png"
        if not src.exists():
            src = INBOX / f"menu_loading_art/loading_{name}.png"
        im = graded_art(src, shade)
        im.save(OUT / f"loading_{name}.jpg", quality=90, optimize=True)
        print(f"loading_{name}.jpg: {im.size}")
    # The boot splash is the first loading frame without its text (see the report for project.godot).
    Image.open(OUT / "loading_ridge.jpg").save(OUT / "boot_splash.png", optimize=True)
    print("boot_splash.png")


if __name__ == "__main__":
    main()
