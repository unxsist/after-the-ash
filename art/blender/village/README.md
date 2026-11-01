# Bloom village kit

Everything in `game/assets/models/village/` and `game/assets/textures/village/` is built from source.
`art/blender/village/build.sh` rebuilds it all (seconds, plus the Godot import). Builds are deterministic.

| Step | Source | Output |
|---|---|---|
| Concept |  `art/inbox/village_concept/` | overview, dusk street, kit sheet (GPT image) |
| Textures |  `art/inbox/village_tex/` -> `art/tools/village_textures.py` | 1024 tiles + normal maps, banner/flame/crop atlases, the totem wrap |
| Huts | `huts.py` (`hut_small`, `hut_medium`, `hut_large`, `hall`) | glb + anchors in `kit.json` |
| Props | `props.py` (fire ring, bench, shrine with the sacred tree, totems, drying rack, woodpile, chopping block, well, fences, crops, clutter) | glb + anchors in `kit.json` |
| Godot | `game/src/tribe/village_kit.gd` | one material per slot name, meshes with materials, anchors |

Shared code: `vk.py` (lathes, cylinders, logs, stones, cloth, ribbons, grass tufts, gourd lanterns, the
`Kit` exporter) on top of `art/blender/veg_common.py`; the sacred tree uses `art/blender/veg_tree.py`.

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
- `kit.json` (Godot coordinates): `radius`, `footprint`, `doors` [{pos, out}], `lanterns`, `chimney`,
  `lights`, the fire's `light`/`flame`, the shrine's `pray` spots, the well's `water` and `spout`,
  woodpile `work` spots, bench `seats`.
- Triangle budgets: huts 5.5-7.5k, hall ~11.5k, shrine with its tree ~14k, props 0.1-1.4k, crops 12.
