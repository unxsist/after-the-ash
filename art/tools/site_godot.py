"""Import settings for the sacred site's and the wildlife's textures (run after a first `godot --headless --import`,
then import again). Without it a new texture has no mipmaps and no compression, which still screenshots don't show:

python3 art/tools/site_godot.py && (cd game && godot --headless --import)
(on the build PC, with Blender's Python: "<blender>/5.2/python/bin/python.exe" -I art/tools/site_godot.py)

VRAM compressed with mipmaps; *_n.png as normal maps (RG); *_mask.png in high quality (BPTC / ASTC),
since the glyph lines live in it; nothing auto-detected later.
"""
import os
import re

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
DIRS = [os.path.join(ROOT, "game", "assets", "models", "sites"), os.path.join(ROOT, "game", "assets", "textures", "sites"),
        os.path.join(ROOT, "game", "assets", "textures", "fauna")]


def patch(path, params):
    with open(path) as fh:
        text = fh.read()
    for k, v in params.items():
        pat = re.compile("^" + re.escape(k) + "=.*$", re.M)
        if pat.search(text):
            text = pat.sub(f"{k}={v}", text)
        else:
            text = text.rstrip("\n") + f"\n{k}={v}\n"
    with open(path, "w") as fh:
        fh.write(text)


def main():
    for d in DIRS:
        for f in sorted(os.listdir(d)):
            if not f.endswith(".png.import"):
                continue
            normal = f.endswith("_n.png.import")
            mask = f.endswith(("_mask.png.import", "_mask2.png.import"))
            patch(os.path.join(d, f), {
                "compress/mode": "2",
                "compress/high_quality": "true" if mask else "false",
                "compress/normal_map": "1" if normal else "2",
                "mipmaps/generate": "true",
                "detect_3d/compress_to": "0",
            })
            print("patched", f)


if __name__ == "__main__":
    main()
