#!/usr/bin/env python3
"""Writes the Godot side of the vegetation set from one table: ShaderMaterials (.tres), one scene per
asset (.tscn, the glb instanced with material overrides on its `mesh` node), glb import settings and
game/assets/models/catalog.json.

python3 art/tools/veg_godot.py      (run after the Blender scripts, then `godot --headless --import`)
"""
import json
import os
import re
import struct

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
GAME = os.path.join(ROOT, "game")
TEX = "res://assets/textures/vegetation/"

# ------------------------------------------------------------------ materials
# name: (folder, shader, params). Strings starting with "tex:" are textures in TEX.
LEAF = {"wind_bend": 0.35, "flutter": 0.06}
BARK = {"moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png"}
# Petals are thin and bright: soft wrap lighting, warm translucency, extra sky light.
BLOSSOM = {"albedo_tex": "tex:leaf_blossom.png", "tint": (1.0, 0.97, 0.95, 1.0),
           "translucency_color": (1.0, 0.93, 0.88, 1.0), "translucency": 2.2, "wrap": 0.65,
           "ambient_strength": 1.7, "card_variation": 0.05, "dry_color": (1.0, 0.9, 0.92, 1.0)}
MATERIALS = {
    # Bloom
    "bark_broadleaf": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf.png", "normal_tex": "tex:bark_broadleaf_n.png", **BARK,
        "moss_amount": 0.55, "tint": (0.92, 0.9, 0.88, 1.0), "wind_bend": LEAF["wind_bend"]}),
    "leaves_broad_a": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_broad_a.png", "tint": (1.0, 1.0, 0.9, 1.0), **LEAF}),
    "leaves_broad_b": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_broad_b.png", "tint": (0.95, 0.98, 0.88, 1.0), **LEAF}),
    "leaves_blossom": ("bloom", "foliage", {**BLOSSOM, **LEAF}),
    "bark_conifer": ("bloom", "bark", {
        "albedo_tex": "tex:bark_conifer.png", "normal_tex": "tex:bark_conifer_n.png", **BARK,
        "moss_amount": 0.2, "tint": (0.85, 0.8, 0.78, 1.0), "wind_bend": 0.22}),
    "leaves_conifer": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_conifer.png", "translucency_color": (0.45, 0.7, 0.3, 1.0),
        "tint": (0.78, 0.86, 0.72, 1.0), "sheen": 0.03,
        "translucency": 0.6, "wind_bend": 0.22, "flutter": 0.03}),
    "bark_shrub": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf.png", "normal_tex": "tex:bark_broadleaf_n.png", **BARK,
        "tint": (0.8, 0.75, 0.7, 1.0), "wind_bend": 0.12}),
    "leaves_bush": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_bush.png", "wind_bend": 0.12, "flutter": 0.05}),
    "blossom_bush": ("bloom", "foliage", {**BLOSSOM, "wind_bend": 0.12, "flutter": 0.05}),
    "grass": ("bloom", "foliage", {
        "albedo_tex": "tex:grass_clump.png", "wind_bend": 0.12, "flutter": 0.02, "alpha_cut": 0.4,
        "tint": (0.72, 0.84, 0.62, 1.0), "translucency": 0.5}),
    "flowers": ("bloom", "foliage", {
        "albedo_tex": "tex:flowers_clump.png", "wind_bend": 0.1, "flutter": 0.02, "alpha_cut": 0.4}),
    "fern": ("bloom", "foliage", {
        "albedo_tex": "tex:fern_frond.png", "wind_bend": 0.08, "flutter": 0.03}),
    # Ash
    "bark_petrified": ("ash", "bark", {
        "albedo_tex": "tex:bark_petrified.png", "normal_tex": "tex:bark_petrified_n.png", **BARK,
        "tint": (0.95, 0.95, 0.97, 1.0), "brightness": 1.3, "roughness": 0.95, "wind_bend": 0.0,
        "ash_base": 0.45,
        "vein_glow": 0.6, "hue_variation": 0.05}),
    "crystal": ("ash", "crystal", {
        "fibre_tex": "tex:crystal_surface.png", "fibre_normal": "tex:crystal_surface_n.png"}),
    "ash_mound": ("ash", "rock", {
        "rock_tex": "tex:rock_surface.png", "rock_normal": "tex:rock_surface_n.png",
        "moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png",
        "ash_normal": "tex:ash_dust_n.png", "ash_base": 1.0, "ash_cover": 1.0, "moss_amount": 0.0,
        "baked_strength": 0.0}),
}
for _r in ("rock_boulder_round", "rock_boulder_flat", "rock_medium_a", "rock_medium_b", "rock_cliff"):
    MATERIALS[_r] = ("rocks", "rock", {
        "rock_tex": "tex:rock_surface.png", "rock_normal": "tex:rock_surface_n.png",
        "moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png",
        "ash_normal": "tex:ash_dust_n.png",
        "baked_normal": f"res://assets/models/rocks/{_r}_n.png", "moss_amount": 0.45})

# ------------------------------------------------------------------ assets
# id: dict(category, materials (per surface), density_hint (instances per m2 inside a patch where
# the asset grows), slope_max_deg, notes). height_m / radius_m in the catalog come from the glb.
ASSETS = {
    "bloom_oak": dict(
        category="bloom", materials=["bark_broadleaf", "leaves_broad_a"],
        density_hint=0.012, slope_max_deg=28,
        notes="Big broadleaf with a full, clumped round crown (12.4 m at scale 1). Scale 0.75-1.0, "
              "random yaw, keep upright. The hero tree of a grove."),
    "bloom_beech": dict(
        category="bloom", materials=["bark_broadleaf", "leaves_broad_b"],
        density_hint=0.02, slope_max_deg=30,
        notes="Younger broadleaf, oval crown, fresh light-green leaves. Scale 0.7-1.15. Mix 2:1 "
              "with the oak in groves."),
    "bloom_blossom": dict(
        category="bloom", materials=["bark_broadleaf", "leaves_blossom", "leaves_broad_b"],
        density_hint=0.006, slope_max_deg=25,
        notes="Fruit tree in pale blossom, low wide crown. An accent: sprinkle sparsely. Scale 0.85-1.15."),
    "bloom_cypress": dict(
        category="bloom", materials=["bark_conifer", "leaves_conifer"],
        density_hint=0.015, slope_max_deg=32,
        notes="Italian cypress column. Lovely in small groups and rows. Scale 0.75-1.2, keep upright."),
    "bloom_thuja": dict(
        category="bloom", materials=["bark_conifer", "leaves_conifer"],
        density_hint=0.02, slope_max_deg=35,
        notes="Slender conical thuja / juniper. Good on slopes and higher ground. Scale 0.7-1.2."),
    "bloom_bush_round": dict(
        category="bloom", materials=["bark_shrub", "leaves_bush"],
        density_hint=0.06, slope_max_deg=38,
        notes="Rounded evergreen shrub. Cluster around trees and at forest edges. Scale 0.6-1.4."),
    "bloom_bush_wide": dict(
        category="bloom", materials=["bark_shrub", "leaves_bush", "blossom_bush"], density_hint=0.04, slope_max_deg=35,
        notes="Low spreading flowering shrub. Scale 0.6-1.3, may tilt up to 10 deg with the slope."),
    "bloom_grass": dict(
        category="bloom", materials=["grass"], density_hint=1.2,
        slope_max_deg=45,
        notes="Meadow grass tuft. Dense MultiMesh carpet, aligned to the ground normal. Scale 0.6-1.4."),
    "bloom_flowers": dict(
        category="bloom", materials=["flowers"], density_hint=0.25,
        slope_max_deg=40,
        notes="Wildflower clump (daisies, buttercups, cornflowers). Mix into the grass in patches."),
    "bloom_ferns": dict(
        category="bloom", materials=["fern"], density_hint=0.2,
        slope_max_deg=40,
        notes="Fern crown. Under and around trees, in shaded and moist spots. Scale 0.6-1.3."),
    # Ash
    "ash_stilled_tall": dict(
        category="ash", materials=["bark_petrified", "crystal"],
        density_hint=0.01, slope_max_deg=30,
        notes="Petrified dead tree, arms raised, snapped tips with crystal growths. No wind. "
              "Scale 0.8-1.2, may lean up to 8 deg."),
    "ash_stilled_gnarled": dict(
        category="ash", materials=["bark_petrified", "crystal"],
        density_hint=0.008, slope_max_deg=30,
        notes="Low twisted petrified tree with long spreading arms. Scale 0.8-1.2."),
    "ash_stilled_snag": dict(
        category="ash", materials=["bark_petrified", "crystal"],
        density_hint=0.015, slope_max_deg=35,
        notes="Thick snapped stone trunk, crystals bursting from the break. Scale 0.7-1.3."),
    "ash_crystal_spire": dict(
        category="ash", materials=["crystal", "ash_mound"],
        density_hint=0.004, slope_max_deg=30,
        notes="Tall selenite spire with satellites, out of an ash mound. A landmark: sparse. "
              "Scale 0.7-1.4, can tilt up to 15 deg."),
    "ash_crystal_cluster": dict(
        category="ash", materials=["crystal", "ash_mound"],
        density_hint=0.01, slope_max_deg=35,
        notes="Fan of crystal blades out of an ash mound. Scale 0.6-1.3."),
    "ash_crystal_small": dict(
        category="ash", materials=["crystal", "ash_mound"],
        density_hint=0.05, slope_max_deg=40,
        notes="Small crystal tuft; scatter generously across the ash. Scale 0.5-1.5."),
    # Rocks
    "rock_boulder_round": dict(
        category="rock", materials=["rock_boulder_round"],
        density_hint=0.01, slope_max_deg=40,
        notes="Large rounded boulder (its lowest ~0.4 m is below the origin, so it sits into slopes). "
              "Any yaw, may tilt freely. Scale 0.8-1.5."),
    "rock_boulder_flat": dict(
        category="rock", materials=["rock_boulder_flat"],
        density_hint=0.01, slope_max_deg=40,
        notes="Large flat-topped boulder with faint layering. Scale 0.8-1.5. Align to the slope."),
    "rock_medium_a": dict(
        category="rock", materials=["rock_medium_a"],
        density_hint=0.05, slope_max_deg=50,
        notes="Medium rock. Scatter in groups around boulders and cliffs. Scale 0.4-1.6."),
    "rock_medium_b": dict(
        category="rock", materials=["rock_medium_b"],
        density_hint=0.05, slope_max_deg=50,
        notes="Medium rock, more upright. Scale 0.4-1.6, any rotation."),
    "rock_cliff": dict(
        category="rock", materials=["rock_cliff"],
        density_hint=0.003, slope_max_deg=60,
        notes="Cliff chunk with horizontal strata. Use on steep slopes and ridges, partly buried; "
              "scale 0.7-1.8 (non-uniform Y 0.8-1.3 is fine)."),
}


def fmt(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(float(v)) if isinstance(v, float) else str(v)
    if isinstance(v, tuple) and len(v) == 4:
        return "Color(%s)" % ", ".join(fmt(float(x)) for x in v)
    if isinstance(v, tuple) and len(v) == 3:
        return "Vector3(%s)" % ", ".join(fmt(float(x)) for x in v)
    raise ValueError(v)


def write_material(name, folder, shader, params):
    ext = [("Shader", f"res://shaders/{shader}.gdshader")]
    lines = []
    for k, v in params.items():
        if isinstance(v, str):
            ext.append(("Texture2D", TEX + v[4:] if v.startswith("tex:") else v))
            lines.append(f'shader_parameter/{k} = ExtResource("{len(ext)}")')
        else:
            lines.append(f"shader_parameter/{k} = {fmt(v)}")
    out = [f'[gd_resource type="ShaderMaterial" load_steps={len(ext) + 1} format=3]', ""]
    for i, (t, p) in enumerate(ext, 1):
        out.append(f'[ext_resource type="{t}" path="{p}" id="{i}"]')
    out += ["", "[resource]", 'shader = ExtResource("1")'] + lines + [""]
    path = os.path.join(GAME, "assets", "models", folder, "materials", name + ".tres")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write("\n".join(out))
    return f"res://assets/models/{folder}/materials/{name}.tres"


def write_scene(asset_id, a, mat_paths):
    cat = {"rock": "rocks"}.get(a["category"], a["category"])
    glb = f"res://assets/models/{cat}/{asset_id}.glb"
    out = [f'[gd_scene load_steps={len(a["materials"]) + 2} format=3]', "",
           f'[ext_resource type="PackedScene" path="{glb}" id="1"]']
    for i, m in enumerate(a["materials"], 2):
        out.append(f'[ext_resource type="Material" path="{mat_paths[m]}" id="{i}"]')
    out += ["", f'[node name="{asset_id}" instance=ExtResource("1")]', "",
            '[node name="mesh" parent="." index="0"]']
    for i, m in enumerate(a["materials"]):
        out.append(f'surface_material_override/{i} = ExtResource("{i + 2}")')
    out.append("")
    path = os.path.join(GAME, "assets", "models", cat, asset_id + ".tscn")
    with open(path, "w") as f:
        f.write("\n".join(out))
    import_settings(os.path.join(GAME, "assets", "models", cat, asset_id + ".glb"), a)
    return f"res://assets/models/{cat}/{asset_id}.tscn"


def import_settings(glb_path, a):
    """No auto-LOD or shadow meshes for card foliage (decimating alpha cards ruins them)."""
    imp = glb_path + ".import"
    if not os.path.exists(imp):
        return
    s = open(imp).read()
    lods = "true" if a["category"] == "rock" else "false"
    s = re.sub(r"meshes/generate_lods=\w+", f"meshes/generate_lods={lods}", s)
    s = re.sub(r"meshes/create_shadow_meshes=\w+", "meshes/create_shadow_meshes=false", s)
    s = re.sub(r"meshes/light_baking=\d+", "meshes/light_baking=0", s)
    with open(imp, "w") as f:
        f.write(s)


def texture_settings():
    """3D textures: VRAM compressed with mipmaps (BC3 / ETC2 / ASTC), normal maps as RG."""
    files = []
    for sub in ("textures/vegetation", "models/rocks"):
        d = os.path.join(GAME, "assets", sub)
        files += [os.path.join(d, f) for f in sorted(os.listdir(d)) if f.endswith(".png.import")]
    for path in files:
        f = os.path.basename(path)
        s = open(path).read()
        normal = f.endswith("_n.png.import")
        cutout = f.split(".")[0] in CUTOUT_TEXTURES
        sets = {
            "compress/mode": "2",
            "compress/high_quality": "false",
            "compress/normal_map": "1" if normal else "2",
            "mipmaps/generate": "true",
            "detect_3d/compress_to": "0",
        }
        for k, v in sets.items():
            s = re.sub(rf"^{re.escape(k)}=.*$", f"{k}={v}", s, flags=re.M)
        with open(path, "w") as fh:
            fh.write(s)


CUTOUT_TEXTURES = {"leaf_broad_a", "leaf_broad_b", "leaf_blossom", "leaf_conifer", "leaf_bush",
                   "grass_clump", "flowers_clump", "fern_frond"}


def glb_bounds(path):
    """(height, horizontal radius) from the POSITION accessor bounds of a glb (Y-up, origin at base)."""
    with open(path, "rb") as f:
        data = f.read()
    length = struct.unpack_from("<I", data, 12)[0]
    gltf = json.loads(data[20:20 + length])
    lo, hi = [1e9] * 3, [-1e9] * 3
    for mesh in gltf["meshes"]:
        for prim in mesh["primitives"]:
            acc = gltf["accessors"][prim["attributes"]["POSITION"]]
            lo = [min(a, b) for a, b in zip(lo, acc["min"])]
            hi = [max(a, b) for a, b in zip(hi, acc["max"])]
    radius = max(abs(lo[0]), abs(hi[0]), abs(lo[2]), abs(hi[2]))
    return round(hi[1], 2), round(radius, 2)


def main():
    texture_settings()
    mat_paths = {n: write_material(n, *spec) for n, spec in MATERIALS.items()}
    catalog = []
    for asset_id, a in ASSETS.items():
        scene = write_scene(asset_id, a, mat_paths)
        cat = {"rock": "rocks"}.get(a["category"], a["category"])
        height, radius = glb_bounds(os.path.join(GAME, "assets", "models", cat, asset_id + ".glb"))
        catalog.append({
            "id": asset_id, "scene": scene, "category": a["category"], "height_m": height,
            "radius_m": radius, "density_hint": a["density_hint"],
            "slope_max_deg": a["slope_max_deg"], "notes": a["notes"]})
    with open(os.path.join(GAME, "assets", "models", "catalog.json"), "w") as f:
        json.dump(catalog, f, indent=2)
        f.write("\n")
    print(f"{len(mat_paths)} materials, {len(catalog)} assets")


if __name__ == "__main__":
    main()
