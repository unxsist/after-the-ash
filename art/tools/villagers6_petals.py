#!/usr/bin/env python3
"""Install the fade-away particle atlas (villager passing: petals and motes of light) from the GPT-image
sheets in art/inbox/villagers6_petals/ into game/assets/textures/fx/petals.png.

    .venv/bin/python art/tools/villagers6_petals.py
    cd game && godot --headless --import

The atlas is 4x2 cells of 256 px, PREMULTIPLIED alpha (src/fx/fade_fx.gd draws it with premultiplied
blending): the top row holds the four petals (colour * alpha, alpha), the bottom row the four motes as pure
light (white * brightness, alpha 0), so motes add light while petals cover what's behind them, in one
material and one draw call. Each sprite is cropped to its bounds with a margin and every cell fades to zero
at its border so mipmaps never bleed between cells.
"""
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "art/inbox/villagers6_petals"
OUT = ROOT / "game/assets/textures/fx/petals.png"
CELL = 256


def border_mask(size, feather=0.1):
    """1 inside, fading to 0 over the outer `feather` of the cell."""
    m = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(m)
    f = int(size * feather)
    d.rectangle([f, f, size - 1 - f, size - 1 - f], fill=255)
    return m.filter(ImageFilter.GaussianBlur(f * 0.5))


def crop_square(img, box, margin=0.14):
    x0, y0, x1, y1 = box
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    half = max(x1 - x0, y1 - y0) * (0.5 + margin)
    return img.crop((int(cx - half), int(cy - half), int(cx + half), int(cy + half)))


def cells(img):
    w, h = img.size
    return [img.crop((x * w // 2, y * h // 2, (x + 1) * w // 2, (y + 1) * h // 2)) for y in range(2) for x in range(2)]


def petal_cells():
    sheet = Image.open(SRC / "villagers6_petals.png").convert("RGBA")
    out = []
    for c in cells(sheet):
        a = c.getchannel("A").point(lambda v: 255 if v > 8 else 0)
        box = a.getbbox()
        sq = crop_square(c, box).resize((CELL, CELL), Image.LANCZOS)
        r, g, b, al = sq.split()
        al = ImageChops.multiply(al, border_mask(CELL))
        # premultiply
        r, g, b = (ImageChops.multiply(ch, al) for ch in (r, g, b))
        out.append(Image.merge("RGBA", (r, g, b, al)))
    return out


def mote_cells(black=10):
    sheet = Image.open(SRC / "villagers6_motes.png").convert("L")
    out = []
    for c in cells(sheet):
        c = c.point(lambda v: max(0, v - black) * 255 // (255 - black))
        box = c.point(lambda v: 255 if v > 4 else 0).getbbox()
        sq = crop_square(c, box, margin=0.08).resize((CELL, CELL), Image.LANCZOS)
        sq = ImageChops.multiply(sq, border_mask(CELL, 0.06))
        zero = Image.new("L", (CELL, CELL), 0)
        out.append(Image.merge("RGBA", (sq, sq, sq, zero)))
    return out


def main():
    atlas = Image.new("RGBA", (CELL * 4, CELL * 2), (0, 0, 0, 0))
    for i, c in enumerate(petal_cells()):
        atlas.paste(c, (i * CELL, 0))
    for i, c in enumerate(mote_cells()):
        atlas.paste(c, (i * CELL, CELL))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    atlas.save(OUT)
    imp = Path(str(OUT) + ".import")
    if not imp.exists():
        imp.write_text(IMPORT)
    print(OUT.relative_to(ROOT), atlas.size)


IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="res://assets/textures/fx/petals.png"

[params]

compress/mode=0
compress/high_quality=false
compress/lossy_quality=0.7
compress/hdr_compression=1
compress/normal_map=0
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/fix_alpha_border=false
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=0
"""

if __name__ == "__main__":
    main()
