#!/usr/bin/env python3
"""Install the GPT-image effect sheets (art/inbox/fx_*) into game/assets/fx/.

    .venv/bin/python art/tools/fx_assets.py
    cd game && godot --headless --import

Sheets on black become greyscale masks (the shaders read brightness as density or light), with the
black level cleaned and every flipbook cell faded to zero at its border so mipmaps don't bleed between
cells. Sheets with real alpha stay RGBA. Each output gets an .import file with mipmaps and lossless
compression (VRAM compression bands soft smoke).
"""
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art/inbox"
OUT = ROOT / "game/assets/fx"

# out name: (source, size, mode, grid (cols, rows) or None, black level)
# mode: "L" brightness mask on black, "RGB" coloured light on black, "RGBA" real alpha.
SHEETS = {
    "smoke.png": ("fx_smoke/fx_smoke.png", 1024, "L", (2, 2), 6),
    "ash_billow.png": ("fx_smoke/fx_ash_billow.png", 1024, "L", (2, 2), 6),
    "ash_puffs.png": ("fx_ash_puffs/fx_ash_puffs.png", 1024, "L", (2, 2), 6),
    "steam.png": ("fx_smoke/fx_steam.png", 1024, "L", (2, 2), 6),
    "dust.png": ("fx_smoke/fx_dust.png", 512, "L", (2, 2), 8),
    "rain_streaks.png": ("fx_rain/fx_rain_streaks.png", 512, "L", (4, 1), 4),
    "splash.png": ("fx_rain/fx_splash.png", 512, "L", (2, 2), 6),
    "ripple.png": ("fx_rain/fx_ripple.png", 512, "L", None, 6),
    "shockwave.png": ("fx_rain/fx_shockwave.png", 1024, "L", None, 6),
    "lava_glow.png": ("fx_fire/fx_lava_glow.png", 512, "RGB", (2, 2), 6),
    "sparks.png": ("fx_fire/fx_sparks.png", 512, "RGB", (2, 2), 6),
    "lava_spatter.png": ("fx_fire/fx_lava_spatter.png", 512, "RGBA", (2, 2), 0),
    "sparkle.png": ("fx_motes/fx_sparkle.png", 512, "L", (2, 2), 6),
    "leaves.png": ("fx_motes/fx_leaves.png", 512, "RGBA", (2, 2), 0),
    "pebbles.png": ("fx_motes/fx_pebbles.png", 768, "RGBA", (3, 3), 0),
    "soft_glow.png": ("title_fx_kit/soft_glow.png", 256, "L", None, 4),
}

# Trail sprites point along their motion with the head at the top (the shaders align the quad's up
# with the velocity); the rain streaks were painted head-down.
FLIP = {"rain_streaks.png"}

IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="res://assets/fx/{name}"

[params]

compress/mode=0
mipmaps/generate=true
mipmaps/limit=-1
process/fix_alpha_border=true
process/premult_alpha=false
detect_3d/compress_to=0
"""


def cell_mask(size: int, grid, feather: int) -> Image.Image:
    """White inside every cell, fading to black over `feather` px at each cell border."""
    m = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(m)
    cw, ch = size / grid[0], size / grid[1]
    for gy in range(grid[1]):
        for gx in range(grid[0]):
            d.rectangle((gx * cw + feather, gy * ch + feather, (gx + 1) * cw - feather - 1,
                         (gy + 1) * ch - feather - 1), fill=255)
    return m.filter(ImageFilter.GaussianBlur(feather / 2))


def clean_black(im: Image.Image, level: int) -> Image.Image:
    """Remaps [level, 255] to [0, 255] so the background is exactly black."""
    if level <= 0:
        return im
    lut = [0 if v <= level else round((v - level) * 255 / (255 - level)) for v in range(256)]
    return im.point(lut * len(im.getbands()))


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (src, size, mode, grid, black) in SHEETS.items():
        path = INBOX / src
        if not path.exists():
            print(f"skip {name}: {src} missing")
            continue
        im = Image.open(path)
        if mode == "RGBA":
            im = im.convert("RGBA")
        else:
            im = clean_black(im.convert("RGB"), black)
            if mode == "L":
                # Brightness, not luma: tinted highlights count fully.
                r, g, b = im.split()
                im = ImageChops.lighter(ImageChops.lighter(r, g), b)
        im = im.resize((size, size), Image.LANCZOS)
        if name in FLIP:
            im = im.transpose(Image.FLIP_TOP_BOTTOM)
        if grid:
            m = cell_mask(size, grid, max(2, size // 128))
            if mode == "RGBA":
                a = ImageChops.multiply(im.getchannel("A"), m)
                im.putalpha(a)
            elif mode == "RGB":
                im = Image.merge("RGB", [ImageChops.multiply(c, m) for c in im.split()])
            else:
                im = ImageChops.multiply(im, m)
        out = OUT / name
        im.save(out, optimize=True)
        imp = out.with_suffix(".png.import")
        if not imp.exists():
            imp.write_text(IMPORT.format(name=name))
        print(f"game/assets/fx/{name}: {im.size} {im.mode}")


if __name__ == "__main__":
    main()
