# Terrain materials

Tileable ground materials for the planet shader. They are generated with GPT image (raw takes in `art/inbox/terrain_*/`) and made game-ready by
`uv run art/tools/texture_tools.py terrain`. Don't edit the PNGs by hand: change the `MATERIALS` table in that script
and rebuild.

Each material has two 1024x1024 RGBA maps:

| File | RGB | A |
|---|---|---|
| `<name>_albedo.png` | albedo, sRGB (sample with `source_color`) | height 0..1, linear, 0.5 is the average level |
| `<name>_nrm.png` | tangent-space normal, OpenGL convention (+Y = up the image), linear | roughness, linear |

- The normal maps are baked at each material's own strength, so `normal_strength` 1.0 looks as intended.
- `materials.json` lists the materials in priority order with `tile_m` (meters per tile), `normal_strength`
  (recommended shader multiplier), base `roughness` and notes.
- Albedo is graded to plausible values (mean linear luminance: ash 0.46, sand 0.33, ash crust 0.24, cliff 0.20,
  rock 0.19, wet sand 0.17, pebbles 0.15, meadow 0.13, grass 0.12, moss 0.09, forest floor 0.08, riverbed 0.08,
  shore rock 0.07, soil 0.07, mud 0.06, basalt 0.05, burnt 0.035).
- The heights are comparable across materials, so they work for height-based blending: grass blades, pebbles and
  crust plates are high, and cracks and gaps are low.
- Import settings (in the `.import` files): VRAM compressed, high quality (BC7 / ASTC), mipmaps on, normal-map
  detection off (it would switch to two-channel RGTC and drop the roughness alpha), and no alpha-border fix (the alpha is
  height, not transparency).
- Rock and cliff strata run along the image X axis: the shader maps texture V to the height (up the planet), so
  strata stay level everywhere on the sphere.
- The ash (v2) ripples' crests run along the image Y axis (the wind blew along +X): the shader turns the top-down
  projection with the prevailing wind.
- Texture set v2 (assets pass 1) added cliff, wet_sand, pebbles, shore_rock, mud, forest_floor, meadow and burnt
  (layers 9-16) and replaced the ash. `art/tools/pack_terrain_arrays.py` packs `materials.json` in order into
  `arrays/`; the shader's layer indices follow that order (new materials go at the end).
