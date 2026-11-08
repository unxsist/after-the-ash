# Bloom village kit

Everything in `game/assets/models/village/` and `game/assets/textures/village/` is built from source.
`art/blender/village/build.sh` rebuilds it all (seconds, plus the Godot import). Builds are deterministic.

| Step | Source | Output |
|---|---|---|
| Concept |  `art/inbox/village_concept/` | overview, dusk street, kit sheet (GPT image) |
| Textures |  `art/inbox/village_tex/` -> `art/tools/village_textures.py` | 1024 tiles + normal maps, banner/flame/crop atlases, the totem wrap |
| Round floors |  `art/inbox/village_plaza/` -> `art/tools/village_textures.py` | the plaza (on its platform, `terrace_plaza`) and the shrine's carved floor (`shrine_floor`) |
| Light cookies |  `art/inbox/village_light/` -> `art/tools/village_light.py` | `village_cookie_{fire,door,lantern,window,glow}.png`: firelight pools projected on the ground (decals) |
| Village v2 art |  `art/inbox/village_v2_*` -> `art/tools/village_textures.py` (its `v2()`) | concept sheets (new buildings, props, a household compound); the meadow, stone-edged lane, painted daub frieze, thatch rim, reed mat, canopy linen, pottery and carved-trim atlases (four strips each), herb and wildflower card atlases |
| M8 world textures | `art/inbox/world_*` -> `art/tools/world_textures.py` (Blender's Python: `blender -b --python art/tools/world_textures.py -- daub stone timber yard`) | `village_daub_wall` (house walls), `village_stone_wall` (platforms), `village_timber` (the `wood` slot: posts and beams), `village_yard` (worn ground and earth plots), each with `_n`; the same tool (`thatch reed pottery cloth canopy wattle`) overwrites `village_thatch`, `village_reed_mat`, `village_pottery`, `village_cloth`, `village_canopy` and `village_wattle`, so `village_textures.py` would bring the old ones back |
| Premium hut kit | `kit_hut.py` (every home and its stages, through `huts.py`; `build()` near, `build_far()` the `<id>_far` meshes), `hut_pilot.py` (its gates: report, sheet, variants; `--export` writes near and far), `art/tools/hut_textures.py` (Blender's Python: `-- panels turf trim cards straw curtain`) from `art/inbox/buildings_*` | `village_hut_trim`, `village_hut_straw`, `village_hut_cards`, `village_turf`, `village_daub_panels`, `village_curtain`, `hut_trim.json`, `hut_straw.json`, `hut_cards.json`, `hut_panels.json`. Recipe and rollout: the working notes |
| Huts | `huts.py` (`hut_small`, `hut_medium`, `hut_large`, `hall`, `hut_double`, `hut_annex`, `hut_porch`, `storehouse`) | glb + anchors in `kit.json` |
| Village v2 props | `props2.py` (`granary`, `drying_shelter`, `lookout_tower`, `potter_yard`, `weaver_shed`, `pots_a/b/c`, `pot_tall`, `ladder`, `screen`, `mats`, `tools`, `canopy`, `planter_log`, `trough`, `carved_post`, `plaza_post`, `gourd_small`, `path_edge(_b)`, `fence_low(_gate)`, `meadow_grass/daisy/buttercup/lupin`) | glb + anchors in `kit.json` |
| Construction stages (M6) | `huts.py` (`roundhouse(stage=0..3)`, `-- stages`) | `<home>_s0..s3` for `hut_small`, `hut_medium`, `hut_large`, `hut_porch`, `hut_double`, `hut_annex`, `hall`: staked plot, pole frame, walls, roof (see below) |
| Village growth (M6) | `growth.py` (`totem_prayer`, `totem_build`, `site_poles`, `site_thatch`, `site_fire`, `site_scaffold`, `site_stake`, `field_tools`, `crop_sprout`, `hearth_small`) | glb + anchors in `kit.json` |
| Props | `props.py` (fire ring, bench, shrine with the sacred tree, totems, drying rack, woodpile, chopping block, well, fences, crops, clutter: baskets, jars, stools, planters, firewood, lantern posts) | glb + anchors in `kit.json` |
| Premium props | `pa_pottery.py` (`jar`, `pot_tall`, `pots_a`, `pots_b`, `pots_c`, `jar_small`, `planter`, `basket`, `basket_tall`, slot `pa_pottery`), `pa_totem.py` (`totem_prayer`, slot `pa_totem`), `pa_gate_totems.py` (`totem_round`, `totem_plank`, `totem_build`, slot `pa_gate`), `pa_wood.py` (`plaza_post`, `carved_post`, `bench`, `stool`, `gourd_small`, `fire_ring`, `planter_log`, `chopping_block`, `firewood`, `ladder`, `tools`, `mats`, slot `pa_wood`), `pa_carved.py` (`lantern_post`, slot `pa_carved`), `pa_common.py` (flower sprigs, slot `pa_flowers`). the working notes | glb, 2048 atlas pages, `kit.json`; 3-6 minutes each on the RX card, so `build.sh` and the default runs of `props.py`, `props2.py`, `growth.py` leave these alone |
| Godot | `game/src/tribe/village_kit.gd` | one material per slot name, meshes with materials, anchors |

`village_test.tscn -- --cpu` builds the real village on the cached ground (heights and life from
`user://world_cache/`) with a plain terrain patch and no wild scatter, and renders Main's camera
presets: about a minute for a set of views, light enough to run outside the render lock. `--kit
--kit-rows=A,B` frames rows of the kit gallery, `--kit-focus=ID` one piece.

Shared code: `vk.py` (lathes, cylinders, logs, stones, cloth, ribbons, grass tufts, gourd lanterns, the
`Kit` exporter) on top of `art/blender/veg_common.py`; the sacred tree uses `art/blender/veg_tree.py`.

## Preview without Godot

`art/tools/village_preview.py` builds pieces with these scripts and renders them with Cycles on the CPU
(game textures at the game's UV scales, alpha-tested foliage; ~15 s, a few hundred MB), for shapes and
detail while the GPU lock is busy:

    blender -b --python art/tools/village_preview.py -- art/work/pv.png hut_medium,planter --cam=12,20,-150 [--glow=3]

## Village v2 notes

- `roundhouse()` options: `roof` (`living` or `thatch`), `wall` (`daub` or `wattle`), `painted` (the Bloom
  frieze on the daub, one 2.7 m x 1.85 m image), `herbs` (drying bundles under the eave by the door),
  `porch` (a canopy on carved posts), `trim_row` (the carved trim strip on the door posts and lintel).
- `compose()` grows two roundhouses into one building (`hut_double`, `hut_annex`): walls and floors
  inside the other part are dropped, the living roofs run into each other. Its `kit.json` entry gains
  `plat` (the platform ellipse, Godot local x/z and semi-axes), `parts` (each dome's centre and wall
  radius) and `chimneys`.
- `vk.pot()` maps the pottery atlas so the paint stays undistorted (one to four strips up the pot).
  `vk.trim_post()` wraps a carved trim strip up a post. `vk.straw_roll()` is a bound straw roll for roof
  edges. `vk.hang_bundle()` and `vk.atlas_clump()` place cards from the herb and wildflower atlases.
- Cloth that lies face-up to the sun (canopies, the loom) uses the opaque `canopy` material, two layers
  back to back: the two-sided cloth shader self-shadows there.
- Every village texture is imported VRAM-compressed with mipmaps (the light cookies stay lossless).

## Conventions

- 1 unit = 1 m, origin at the base centre, Blender Z-up. Fronts and doors face Blender +Y, which is
  Godot -Z (a node's forward), so `Basis.looking_at(toward_centre, up)` turns a door to the fire.
- Walls, posts and stones reach 0.3-0.4 m below the origin so buildings sink into slopes.
- Material slots by name (`vk.SURFACES`): `daub`, `wattle`, `wood`, `carved`, `roof`, `thatch`, `stone`,
  `stonewall`, `carved_stone`, `cloth`, `ribbon`, `gourd`, `rope`, `interior`, `logend`, `ember`, `clay`,
  `water`, `totem` use `game/shaders/village/village.gdshader` (`village_cloth.gdshader` for cloth and
  ribbons); `grass`, `flowers`, `ivy`, `leaves`, `blossom`, `bark` reuse the Bloom vegetation materials;
  `herbs` and `crop` are foliage materials on village textures.
- Vertex colour: village surfaces carry RGB = tint x ambient occlusion and A = sway weight (cloth,
  ribbons, hanging lanterns); foliage cards use the vegetation convention (R bend, G phase, B AO,
  A flutter).
- Tiling UVs are in metres; each material scales them (`uv_scale`). The door cloth maps onto the first
  column of the banner atlas and the shader picks one of four emblems per building (`variant`).
- `kit.json` (Godot coordinates): `radius`, `footprint`, `doors` [{pos, out}], `windows` [{pos, out}],
  `eave` (thatch lip height), `lanterns`, `chimney`, `lights`, the fire's `light`/`flame`, the shrine's
  `pray` spots, `lanterns` and `lamps`, the well's `water` and `spout`, woodpile `work` spots, bench `seats`.
- Huts have small lattice windows (the `interior` material behind sticks): VillageLife lights them
  per household (`lit` instance uniform) with a halo and a small pool of light outside.
- Triangle budgets: huts 5.9-8.5k, hall ~13k, shrine with its tree ~14k, props 0.1-1.4k, crops 12.

## Milestone 6: the village grows

- **Construction stages** come from the finished houses' own code: `roundhouse(..., stage=k)` builds only
  what stands at stage k, with the finished house's geometry for every part that exists (`stage=None` is
  the finished house, unchanged). 0 `staked`: pegs on the wall line joined by a cord, the doorway marked by
  tall pegs with ribbon tags, a centre peg with the cord that drew the circle, the base stones. 1 `frame`:
  posts, door posts and lintel, ring beam, bent rafters to a crown hoop with two hoops across, wattle begun
  at the foot. 2 `walls`: woven all round, daubed most of the way (the last stretch bare wattle), the roof
  still a frame. 3 `roof`: the straw roll and the thatch on, turf sods laid on the lower dome with grass
  standing up along their edge, the smoke pot. `compose()` grows staged parts together for the double and
  annex homes. Stage meshes share the kit materials (no new shaders or textures).
- **Site props** (`growth.py`): a pole stack on sleepers, straw bundles and turf sods, the builders' cooking
  fire (stones, embers, a pot on a tripod; `light`/`flame` anchors), a lashed pole scaffold with a plank
  platform, a plot peg with a ribbon tag, a field's tools and seed basket, seedlings (the crop atlas).
- **Totems**: `totem_prayer` (a stout post carved with the leaf band, an ember heart in a sun of carved
  leaves front and back, a crown of leaf blades round an ember bowl, a gourd lantern on a carved arm,
  ribbons, and an offering stone before it with clay bowls, an ember lamp and flowers; anchors `lanterns`,
  `lamps`, `offering`), `totem_build` (a post carved with chevrons, ribbons wound both ways like a maypole,
  an ember inlay, leaf blades on top, a gourd lantern, a ring of marking stakes with ribbon tags, a bundle
  of stakes tied to it and a coil of cord).
- `hearth_small`: a hamlet's fire (a ring of stones, embers, a low log teepee).
- Preview: `village_preview.py` knows the stage ids (`hut_small_s2`) and the growth props.
