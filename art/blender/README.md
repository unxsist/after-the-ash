# Vegetation, crystals and rocks

Everything in `game/assets/models/{bloom,ash,rocks}` and `game/assets/textures/vegetation` is built
from source by scripts. `art/blender/build_all.sh` rebuilds the whole set (about a minute plus the
Godot import). Builds are deterministic.

| Step | Script | Output |
|---|---|---|
| Textures | GPT image → `art/inbox/veg_*/` | raw 2D sources |
| Processing | `art/tools/veg_process.py` (uv) | 1024² textures, colour bleed under alpha, seamless tiles, normal maps from luminance |
| Trees | `bloom_trees.py` (oak, beech, blossom, cypress, thuja) | glb |
| Bushes, ground cover | `bloom_small.py` | glb |
| Ash | `ash_set.py` (stilled trees, crystals) | glb |
| Rocks | `rocks.py` | glb + baked `<id>_n.png` |
| Godot side | `art/tools/veg_godot.py` | materials (`.tres`), one `.tscn` per asset, `.import` settings, `catalog.json` |

Shared code: `veg_common.py` (mesh building, tubes, glTF export) and `veg_tree.py` (space colonization
skeletons, pipe-model radii, bark tubes, leaf-card crowns). `preview.py` renders a quick Cycles clay
view of glb files for shape checks: `blender -b --python art/blender/preview.py -- out.png a.glb b.glb`.

## Conventions

- 1 unit = 1 m, origin at the base centre, Blender Z-up (exported as glTF Y-up). Trunks and rocks
  reach ~0.4 m below the origin so they sit into slopes.
- Each glb has one object named `mesh`, one surface per material slot; the `.tscn` instances the glb
  and sets `surface_material_override/N` on `mesh`.
- Vertex colour (float, exported as COLOR_0):
  - R: wind bend weight, 0 at the trunk base, 1 at branch tips (identical on bark and leaves, so the
    leaves stay on their branches)
  - G: flutter phase per leaf card (per branch on bark, per crystal on crystals)
  - B: ambient occlusion (crown depth, clump undersides, Cycles-baked on rocks)
  - A: leaf cards: flutter weight (0 at the attachment, 1 at the free edge). Rocks: convexity for
    edge wear. Crystals: 0 at the root, 1 at the tip.
- Leaf-card normals are bent outward from their clump and the crown, so crowns shade as soft volumes.
- Triangle budgets: broadleaf ≤ 8k, conifers ≤ 6k, bushes ≤ 2k, ground cover ≤ 400, stilled trees ≤ 4k,
  crystals ≤ 2k, rocks ≤ 3k.

## Shaders (`game/shaders/`)

`foliage`, `bark`, `rock`, `crystal`. All include `planet_light.gdshaderinc` and add sky light as
emission. Per instance: `INSTANCE_CUSTOM.x` = variation seed, `.y` = ash dusting (zeros are fine).
Wind: the global `wind` vector; keep `wind_bend` equal on a tree's bark and leaf materials.

## Gallery

`game/scenes/gallery.tscn` (`src/dev/gallery.gd`):
`--gallery=bloom|ash|rocks|all --time=day|dusk|night [--focus=<id>] [--fast]`, used with `--shot=`.
`--fast` (smaller shadow atlas, no SSAO) is for iterating on a software renderer.
