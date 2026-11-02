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

Quick clay contact sheets without Blender (numpy + PIL, a second or two; for iterating on clips):

```sh
.venv/bin/python art/blender/villagers/vpreview.py build [--variants=man,woman] \
    [--phases=8 | --at=0.3,0.5] [--yaw=-35 | --side] [--elev=12] [--cell=170x250] [--out=art/work/villagers6/x.png]
```

Game contact sheets of the Milestone 6 clips and the fade, weary and arrival effects, all in one run:
`godot --rendering-driver vulkan --fixed-fps 10 res://scenes/dev/villagers_v3_test.tscn -- --out=DIR`.

## Files

| File | What |
|---|---|
| `vrig.py` | Skeleton (50 bones: body, braid chain, two-segment fingers and thumbs, prop bones), FK, two-bone IK, `HAND_POSES` |
| `vbody.py` | Meshes from lofted rings: heads, hair styles, garments, jewellery, props, the ten outfits (`build`), optional parts (`PARTS`, `EXCLUSIVE`) |
| `vanims.py` | Clips: idle, walk, carry, chop, farm, pray, dance, sit (`TribeDefs.ANIMS`), the idle variants talk and stretch, and Milestone 6's build, carry_pole, cheer, run, look_up, weary, lie (`TribeDefs.ANIMS_M6`) |
| `vpreview.py` | Clay contact sheets of a clip without Blender (numpy + PIL) |
| `vbake.py` | Per frame: solve, braid/tail simulation, skinning, cloth pushed out of legs and arms, normals; shared VAT columns |
| `build_villagers.py` | Exports `villager_<v>.glb`, `_vat.exr` (positions), `_nrm.png` (normals), `villagers.json`; bakes vertex AO |
| `atlas_layout.json` | 2048 px atlas rects (shared with `art/tools/villager_atlas.py`) |

## Milestone 6 clips (villagers v3)

| Clip | What | Frames |
|---|---|---|
| build | drives a stake at waist height: the left hand steadies it, a mallet comes down three times, then a shake to test it | 24 |
| carry_pole | walking with a frame pole (men, boys, the gatherer) or a bundle of thatch (women, girls, elders' wives, the keeper) on the right shoulder; speed like carry | 16 |
| cheer | arms flung up, a hop, a happy bounce (elders rise on their toes, the mother waves one arm) | 20 |
| run | a light, slightly panicked run with a flight phase (elders hurry without one, the mother clutches the baby) | 12 |
| look_up | face to the rain, palms up and out | 24 |
| weary | sitting slumped, knees up, forearms on the knees, slow breaths, once a tired look up | 24 |
| lie | **once**: kneel, lean on the left hand, down on the hip, then on the side with the cheek on the hand; holds | 28 |

Toddlers skip build and carry_pole (`vanims.SKIP`; Crowd falls back through `TribeDefs.CLIP_FALLBACK`).
`lie` is a once-clip (`vanims.ONCE`, `"once": true` in villagers.json): it plays from its first frame and the
shader holds its last. It's built from key poses blended as local rotations (`KeyPose`, `blend_keys`) and lifted
so nothing sinks into the ground. Props: `mallet` and `stake` (build; the stake is stretched to the strike
height), `pole` (a pole or, for `vbody.THATCH`, a thatch bundle).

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
- Every clip has a fixed frame count (`vbake.CLIP_FRAMES`); the shader interpolates. Slow clips get fewer
  frames per second: the VAT holds every frame of every clip in two textures per variant (positions RGBA16F,
  normals RGBA8: 12 bytes per column per frame, about 115 MB for all ten variants with the Milestone 6 clips).
- The dance travels sideways at `vanims.SIDE_SPEED`; Tribe plays it at `ring speed / side speed` so the
  planted feet never slide. Change both together.
- New garments that hang below the hips go into `m.cloth` (kind "skirt", optional `pad`) so the baker
  pushes them out of the legs.
- 2D art comes from GPT image, never painted in code.
