# Villagers (Bloom people)

Ten villager variants on one skeleton, baked to vertex animation textures (VAT) and drawn by
`game/src/tribe/crowd.gd` with `game/shaders/villagers/villager.gdshader` (one MultiMesh per variant).

```sh
uv run art/tools/villager_atlas.py                      # texture atlas from the GPT-image sheets
blender -b --python art/blender/villagers/build_villagers.py [-- --only=woman,keeper]
cd game && godot --headless --import && python3 ../art/tools/villager_godot.py && godot --headless --import
```

Clay previews (Cycles, fast; vertex colours by material slot, `--no-ao` skips the AO bake):

```sh
blender -b --python art/blender/villagers/build_villagers.py -- --preview=idle:0.3,dance:0.1 \
    --only=woman,man --preview-out=$PWD/art/work/villagers/p.png [--preview-cam=x,y,z --preview-look=x,y,z]
```

Game lineups (no world generation): `art/tools/villager_lineup.sh NAME:--clip=idle,--copies=1,...`.

## Files

| File | What |
|---|---|
| `vrig.py` | Skeleton (47 bones: body, braid chain, two-segment fingers and thumbs, prop bones), FK, two-bone IK, `HAND_POSES` |
| `vbody.py` | Meshes from lofted rings: heads, hair styles, garments, jewellery, props, the ten outfits (`build`), optional parts (`PARTS`, `EXCLUSIVE`) |
| `vanims.py` | Clips: idle, walk, carry, chop, farm, pray, dance, sit (`TribeDefs.ANIMS`) plus the idle variants talk and stretch |
| `vbake.py` | Per frame: solve, braid/tail simulation, skinning, cloth pushed out of legs and arms, normals; shared VAT columns |
| `build_villagers.py` | Exports `villager_<v>.glb`, `_vat.exr` (positions), `_nrm.png` (normals), `villagers.json`; bakes vertex AO |
| `atlas_layout.json` | 2048 px atlas rects (shared with `art/tools/villager_atlas.py`) |

## Variants

woman, man, elder_woman, elder_man, girl, boy, keeper (shrine keeper, elder priestess), gatherer (young
forager), mother (baby in a sling), toddler. Each has every clip; toddlers dig instead of chopping and
farming, point and reach instead of talking and stretching, and bounce in place instead of the ring dance.

## Data packed for the shader

- UV2.x: VAT column (vertices that move exactly alike share one).
- UV2.y: material slot + 8 x load id + 32 x optional part + 0.05 + 0.9 x AO. Slots: 0 skin, 1 hair,
  2-4 dyes A-C, 5 natural (wood, beads, leather), 6 flowers and leaves, 7 dye D.
- Instance COLOR and CUSTOM: see the shader's header (four dyes, skin and hair tone, load, flags for
  flowers, hut dissolves, optional garments and the second pattern set).

## Rules of thumb

- Keep 2.5-4k triangles per villager including props (`villagers.json` lists them per part).
- Every clip has a fixed frame count (`vbake.CLIP_FRAMES`); the shader interpolates.
- The dance travels sideways at `vanims.SIDE_SPEED`; Tribe plays it at `ring speed / side speed` so the
  planted feet never slide. Change both together.
- New garments that hang below the hips go into `m.cloth` (kind "skirt", optional `pad`) so the baker
  pushes them out of the legs.
- 2D art comes from GPT image, never painted in code.
