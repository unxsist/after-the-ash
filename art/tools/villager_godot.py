"""Import settings for the villager crowd assets (run after a first `godot --headless --import`, then
import again).

  villager_<variant>.glb: no vertex compression (TEXCOORD_1 holds exact VAT column indices), no LODs and
      no shadow meshes (both would merge or drop vertices the VAT shader addresses by index)
  villager_<variant>_vat.exr: raw half floats (VRAM uncompressed, no mipmaps, never recompressed for 3D)
  villager_<variant>_nrm.png: raw RGBA8 normals (lossless, no mipmaps, never recompressed for 3D)
  villager_atlas.png: VRAM compressed with mipmaps; alpha is a tint mask, so no alpha-border fixing

python3 art/tools/villager_godot.py
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GAME = ROOT / "game"

GLB = {
    "meshes/force_disable_compression": "true",
    "meshes/generate_lods": "false",
    "meshes/create_shadow_meshes": "false",
    "meshes/light_baking": "0",
    "meshes/ensure_tangents": "false",
}
VAT = {
    "compress/mode": "3",
    "mipmaps/generate": "false",
    "process/fix_alpha_border": "false",
    "process/premult_alpha": "false",
    "process/hdr_as_srgb": "false",
    "process/size_limit": "0",
    "detect_3d/compress_to": "0",
}
NRM = {
    "compress/mode": "0",
    "mipmaps/generate": "false",
    "process/fix_alpha_border": "false",
    "process/premult_alpha": "false",
    "process/size_limit": "0",
    "detect_3d/compress_to": "0",
    "roughness/mode": "0",
    "compress/normal_map": "2",
}
ATLAS = {
    "compress/mode": "2",
    "compress/high_quality": "true",
    "mipmaps/generate": "true",
    "process/fix_alpha_border": "false",
    "process/premult_alpha": "false",
    "detect_3d/compress_to": "0",
}


def patch(path, params):
    imp = Path(str(path) + ".import")
    if not imp.exists():
        print("missing (import first):", imp.relative_to(ROOT))
        return
    text = imp.read_text()
    changed = False
    for k, v in params.items():
        pat = re.compile(r"^" + re.escape(k) + r"=.*$", re.M)
        line = f"{k}={v}"
        if pat.search(text):
            new = pat.sub(line, text)
        else:
            new = text.replace("[params]\n", "[params]\n" + line + "\n")
        changed |= new != text
        text = new
    if changed:
        imp.write_text(text)
        print("patched", imp.relative_to(ROOT))


models = GAME / "assets" / "models" / "villagers"
for glb in sorted(models.glob("villager_*.glb")):
    patch(glb, GLB)
for exr in sorted(models.glob("villager_*_vat.exr")):
    patch(exr, VAT)
for png in sorted(models.glob("villager_*_nrm.png")):
    patch(png, NRM)
patch(GAME / "assets" / "textures" / "villagers" / "villager_atlas.png", ATLAS)
