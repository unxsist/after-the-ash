#!/usr/bin/env python3
"""Pack the terrain materials into two vertical strips imported as Texture2DArrays.

    .venv/bin/python art/tools/pack_terrain_arrays.py

Reads game/assets/textures/terrain/materials.json (its order is the shader's layer order) and writes
game/assets/textures/terrain/arrays/{albedo,normal}_array.png plus .import files that make Godot
import them as 2D arrays (one slice per material) with mipmaps and VRAM compression.
"""
import json
import re
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
TERRAIN = ROOT / "game/assets/textures/terrain"
OUT = TERRAIN / "arrays"

IMPORT = """[remap]

importer="2d_array_texture"
type="CompressedTexture2DArray"

[params]

compress/mode=2
compress/high_quality=true
compress/lossy_quality=0.7
compress/hdr_compression=1
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
slices/horizontal=1
slices/vertical={n}
"""


def main() -> None:
    mats = json.loads((TERRAIN / "materials.json").read_text())
    OUT.mkdir(exist_ok=True)
    for kind, key in (("albedo", "albedo"), ("normal", "normal")):
        tiles = [Image.open(TERRAIN / m[key]).convert("RGBA") for m in mats]
        w, h = tiles[0].size
        strip = Image.new("RGBA", (w, h * len(tiles)))
        for i, t in enumerate(tiles):
            assert t.size == (w, h), f"{mats[i]['name']} is {t.size}, expected {(w, h)}"
            strip.paste(t, (0, i * h))
        path = OUT / f"{kind}_array.png"
        strip.save(path, optimize=True)
        imp = path.with_suffix(".png.import")
        if not imp.exists():
            imp.write_text(IMPORT.format(n=len(tiles)))
        else:  # keep Godot's uid and paths, update the slice count
            imp.write_text(re.sub(r"slices/vertical=\d+", f"slices/vertical={len(tiles)}", imp.read_text()))
        print(f"{path.relative_to(ROOT)}: {len(tiles)} x {w}x{h}")


if __name__ == "__main__":
    main()
