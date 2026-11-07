# Vegetation, crystals and rocks

Everything in `game/assets/models/{bloom,ash,rocks}` and `game/assets/textures/vegetation` is built
from source by scripts. `art/blender/build_all.sh` rebuilds the whole set (about a minute plus the
Godot import). Builds are deterministic.

| Step | Script | Output |
|---|---|---|
| Textures | GPT image → `art/inbox/veg_*/` | raw 2D sources |
| Processing | `art/tools/veg_process.py` (uv) | 1024² textures, colour bleed under alpha, seamless tiles, normal maps from luminance |
| Trees | `bloom_trees.py` (oak, beech, blossom, cypress, thuja, giant oak, willow, olive, birch clump) | glb + `<id>_far.glb` |
| Bushes, ground cover | `bloom_small.py` (bushes, broom, grass, tall grass, flowers, wildflowers, ferns, reeds, moss) | glb |
| Ash | `ash_set.py` (stilled trees, bleached snag, charred stump and log, dead shrub, six crystal shapes) | glb (+ `_far` for dead trees) |
| Rocks | `rocks.py` (boulders, medium rocks, the retired cliff) | glb + baked `<id>_n.png` |
| Rocks v2 | `rocks_sdf.py` (sea stack, ledge, sea boulder, mossy boulder: SDF sculpts; scree and pebble patches) | glb + baked `<id>_n.png` |
| Premium rocks | `rocks_premium.py` (`rock_boulder_round`, `rock_outcrop`, on `rocks_chisel.py` and `rocks_premium_build.py`) and `sites/site_stone_chisel.py` (`site_stone_a`). Recipe: the working notes | glb, baked `_n.png`, mask `_m.png` (or `_mask.png`, `_mask2.png`); their materials are hand-set, `veg_godot.py` leaves them alone |
| Godot side | `art/tools/veg_godot.py` | materials (`.tres`), one `.tscn` per asset, `.import` settings, `catalog.json` |

**M8 world:** some textures now come from newer GPT images, processed by `art/tools/world_textures.py` in Blender's own
Python (`blender -b --python art/tools/world_textures.py -- bark rock leaf_oak leaf_blossom leaf_bush`), because
the build PC has no system Python: `bark_broadleaf7`, `rock_warm` (inland boulders and stones), and the `leaf_oak7`, `leaf_blossom7`
and `leaf_bush7` spray atlases (a new birch atlas came out worse than the old one and was not used). Running `veg_process.py` on the old sources brings the old
ones back, so re-make those from `art/inbox/world_*` instead. After a spray atlas changes, rebuild the trees that use it
(the stalk points in `atlas.json` move).

The premium asset pass builds on `lib/` (see `lib/README.md` and the working notes): modelling helpers, the geometry report, the render rig, bakes, UVs, export.

Premium vegetation (`bloom_oak`, `bloom_bush_round`): `veg_lobed.py` (lobed crowns, one SDF skin for the wood) and `bloom_premium.py` (the species), atlases from `art/tools/veg_clusters.py`, review helpers in `art/tools/veg_review/`. Recipe, commands and the rollout list: the working notes. `bloom_trees.py` and `bloom_small.py` no longer list these two ids, so a full build leaves them alone: run `bloom_premium.py` for them. `veg_godot.py` still writes their scenes; pass it `-- --only=...`.

Shared code: `veg_common.py` (mesh building, tubes, glTF export) and `veg_tree.py` (space colonization
skeletons, pipe-model radii, bark tubes, leaf-card crowns). `preview.py` renders a quick Cycles clay
view of glb files for shape checks: `blender -b --python art/blender/preview.py -- out.png a.glb b.glb`.

## Vegetation v2 (2026-11-01)

- **Textures** (old-oak, birch, olive, charred barks; coastal and lichen
  rock) and (willow, olive, broom, reeds, tall grass, wildflowers), GPT
  image, processed by `veg_process.py` like the first set.
- **Trees** (`bloom_trees.py` `tree()`): one or more `Stem`s (trunk polyline plus scaffold limbs that
  space colonization grows from, `veg_tree.scaffold`), surface roots (`veg_tree.build_roots`), root
  flare and bark ridges, clumped crowns, willow curtains (`hanging`). Every tree is written twice: the
  near mesh and `<id>_far.glb` (trunk and main limbs as coarse tubes, ~1/7 of the cards at twice the
  size, same materials and vertex colours, ~350-650 triangles; 1.8k for the giant oak). Scatter draws
  the far mesh beyond ~170 m (`far_scene` in the catalog).
- **Rocks** (`rocks_sdf.py`): signed distance fields in numpy (strata, wave-cut notch, joints, tafoni
  pits, tilted fins), meshed with OpenVDB, decimated and baked high to low with the helpers of
  `sites/site_common.py`; vertex AO and convexity come from the field.
- **Gallery**: `--gallery=trees|bloom|ash|rocks|all|lod`, and `--gallery=map` (no 3D): generates the
  world, runs Scatter, prints instances / MultiMeshes / triangles per kind and draws a top-down
  placement map around an oasis (`--map=out.png --map-size=500 --map-kinds=a,b`).
  `art/tools/veg_gallery.sh` wraps a gallery shot with timing and peak memory;
  `art/tools/veg_shots.sh` renders the player-camera views (through `tools/heavy.sh`).

## Vegetation v3: the nature pass (M7, 2026-11-03)

- **Textures** (GPT image):
  2 x 2 **spray atlases** (oak, birch, bush, conifer, olive, blossom, willow; four different painted twig
  sprays per texture, stalk at each quadrant's bottom centre), painted **far-crown masses** (`leaf_far7`),
  a painted broadleaf bark (`bark_broadleaf7`) and a **grass blade atlas** (`grass_blades7`, 16 columns).
- **Processing** (`art/tools/veg_process.py`): crisp masks (GPT's halos dropped), each quadrant re-laid to
  fill it, its stalk point written to `game/assets/textures/vegetation/atlas.json`; every cutout's alpha
  becomes a distance ramp across the silhouette (0.5 on the edge, ±5 px), and `coverage.json` gets per-mip
  alpha multipliers that keep mip 0's coverage at the cut. `veg_godot.py` writes them into the foliage
  materials (`alpha_mip_scale`).
- **Spray-card crowns** (`veg_tree.build_sprays`): each card hangs from a twig node by its painted stalk,
  points outward from its foliage clump (never straight up), faces up and out, droops and is folded along
  its midrib (3 x 3 vertices, 8 triangles). Clump and crown normals and AO as before. Far LODs: a sixth to
  an eighth of the cards at about twice the size, or (oak, giant oak, beech, birch) painted crown masses
  hugging the clumps (`leaves_far` slot, `far_materials` in `veg_godot.py`, tinted to each species).
  Conifers sweep scale-leaf sprays along their whorls; willows hang quadrants of the willow atlas.
- **Grass blades** (`bloom_small.py` `grass_blades`): the near grass field's clumps (11 blades x 3 segments,
  and a 7-blade single-segment far clump); NORMAL carries each vertex's sideways direction and COLOR.a its
  half width, so `grass_field.gdshader` can widen distant blades (see `src/planet/grass_field.gd`).
- **Catalog aliases**: `rock_scree_slope` and `rock_shards_slope` reuse the scree and medium-rock scenes
  with their own ecology (steep slopes).
- **Anti-aliasing**: the foliage is alpha-tested (opaque pass, shadows) and relies on the temporal resolve
  the light part picks (FSR 2 native AA on High and Ultra, TAA on Medium, SMAA on Low, no MSAA), so
  no alpha to coverage. The fast per-card flutter fades out beyond ~30-80 m (vertex animation has no
  motion vectors, so far away it would only crawl); the slow sway stays.
- **The village meadow** (`village.gd` `_garden`) plants its tall-grass waves with `bloom_tallgrass`: the
  kit's straw-plume clumps read as pale, fuzzy blobs from the village camera.
- **Checks**: `scenes/dev/nature_shader_check.tscn` (compiles the foliage and grass-field shaders),
  `scenes/dev/nature_marsh_test.tscn` (reeds and willows on a fake marsh), `gallery.tscn --gallery=map`
  (counts per kind, with ash dust), `--gallery=views --views=meadow` (a low camera on the most living
  ground beside the village).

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
- Triangle budgets: broadleaf ≤ 8k (the giant oak, a rare landmark, 29k), far LODs ≤ 700 (giant 1.8k),
  conifers ≤ 6k, bushes ≤ 2k, ground cover ≤ 450, stilled trees ≤ 4k, crystals ≤ 2k, rocks ≤ 3.2k.

## Shaders (`game/shaders/`)

`foliage`, `bark`, `rock`, `crystal`. All include `planet_light.gdshaderinc` and add sky light as
emission. Per instance: `INSTANCE_CUSTOM.x` = variation seed, `.y` = ash dusting (zeros are fine).
Wind: the global `wind` vector; keep `wind_bend` equal on a tree's bark and leaf materials.

## Gallery

`game/scenes/gallery.tscn` (`src/dev/gallery.gd`):
`--gallery=bloom|ash|rocks|all --time=day|dusk|night [--focus=<id>] [--fast]`, used with `--shot=`.
`--fast` (smaller shadow atlas, no SSAO) is for iterating on a software renderer.
