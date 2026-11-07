# Villagers (Bloom people)

Since 2026-11-07 every villager is a **Meshy model** (`meshy_villager.py`), made from the concept sheets in
`art/inbox/chars/<name>/<name>.png`, on the old 50-bone skeleton (`vrig.py`) with every clip (`vanims.py`). They're
drawn by `game/src/tribe/crowd.gd` with `game/shaders/villagers/villager.gdshader`. The lofted bodies (`vbody.py`) are
retired. Only their props are still used: tools, loads, staffs, the stake and the pole.

```sh
blender -b --python art/blender/villagers/meshy_villager.py -- <model>       # every variant of the model, ~20 s
blender -b --python art/blender/villagers/meshy_villager.py -- <model> --preview=walk:0.25,lie:1 [--preview-yaw=-30]
blender -b --python art/blender/villagers/meshy_villager.py -- <model> --preview-layers=1   # the colour layers on the model
```

Meshy results are in `build/meshy/<name>/` (outside git).

## Models and variants (`meshy_villager.MODELS`, `VARIANTS`)

| Model | Variants (clips they play) | Notes |
|---|---|---|
| man | man | layers: olive sash and rust trousers recoloured |
| woman | woman, gatherer, mother (woman's clips, no baby) | skirt |
| elder_man | elder_man | robe; layers recolour the orange scarf |
| elder_woman | elder_woman (staff), keeper (keeper staff, cream layer) | robe, shawl |
| girl, boy | girl, boy | layer 3 is the Tide's indigo (Noa and Rii: `Crowd.TIDE_LAYER`) |
| toddler | toddler | the boy at 0.86 m, his textures |
| ilu, oru, mimi, sela, nahla | the same (ilu: keeper clips, oru: elder_staff, mimi: girl, sela: gatherer, nahla: woman) | one layer |

## What the builder does

1. **The rest pose.** The arms come down from Meshy's A-pose to the villager rest pose (`arm_out` per model), using
   Meshy's own weights.
2. **The skeleton.**
   - `vrig.Skeleton(P, joints=..., mitten=True)` takes every body joint from Meshy, made symmetric.
   - The proportions the clips read (`P`: leg, chest_d, hip_r, hand, ...) are measured on the mesh.
3. **The weights.** Meshy's bones map to the villager bones by name (`MAP`).
   - The mitten hands: the four fingers go to the middle finger chain and the thumb to the thumb chain. The blend
     across the knuckles goes by distance along the hand.
   - **The fingers curl only to a hook** (`vrig.apply_hands`): a full fist crumpled the low-poly mitten like paper.
   - Skirts and robes blend both thighs by side, with the pelvis near the waist and the shins toward the hem.
   - Sleeves, shawls and mantles follow the arms.
4. **Normals.** They're recomputed smooth per position, but only across faces within 70°.
   - Meshy splits its normals by angle, so the low-poly limbs came out flat-shaded, and the normal map doesn't hide
     that.
   - The normal map is applied in the shader before the ambient terms.
5. **Bake.** Each variant's clips go into **bone columns**: two RGBA32F texels per bone and frame (translation +
   visible, rotation quaternion), in Godot axes.
   - The shader skins every vertex with up to four bones (`CUSTOM0` = bone columns, `CUSTOM1` = weights).
   - Fast clips get more frames, doubled until no bone turns more than 15° between frames. The shader blends bone by
     bone, so a 60° step (the mallet strike) tore the elbow.
   - `GROUNDED` clips (pray, sit, weary, lie) put the lowest non-cloth point of the body on the ground, frame by frame.
6. **Textures** go to `game/assets/models/villagers/tex/`:
   - `<model>_albedo.jpg` is a vertical strip of colour layers, imported as a Texture2DArray. Layer 0 is Meshy's; the
     others recolour garment hue windows (`WINDOWS`, `PALETTE`) and keep the weave.
   - `<model>_normal.webp` is lossless and holds the material class in alpha (1 skin, 0.5 hair, 0 cloth).
   - All are full size and padded (`meshy_tex.py`).
   - Never downscale or JPEG the normal map.
7. **Distance versions.** Blender's decimate makes `_far` (a fifth of the triangles) and `_far2` (about 1k triangles).
   `Crowd` draws them by distance (`FAR_DIST`, `FARTHEST_DIST`). Every shadow comes from `_far2`.

The props are vbody's builders on the fitted skeleton, sampling `assets/textures/villagers/villager_atlas.png`.
`villagers.json` lists per variant: model, texture source (`tex`), layers, clip table, height and stake offset.

## Files

| File | What |
|---|---|
| `meshy_villager.py` | the builder (above) |
| `meshy_tex.py` | texture padding (from an earlier game) |
| `vrig.py` | skeleton (50 bones), FK, two-bone IK, `HAND_POSES` (mitten mode) |
| `vanims.py` | the clips (`ALIAS` gives named villagers a crowd variant's moves) |
| `vbake.py` | frame counts, clip timing, the old per-vertex baker (no longer used for the crowd) |
| `vbody.py`, `build_villagers.py`, `vpreview.py` | the old lofted villagers (retired; vbody's prop builders are still used) |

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

## Rules of thumb

- Check every model up close on the build PC: `tribe_test --lineup --clip=... --variants=... --base-look --cam=... --look=...`
  (`--shader=name:value` sets crowd shader parameters, `--yaw` turns people). `villagers_v3_test` renders clip sheets,
  including the named five.
- Watch the hands and any raised arm in fast clips. Watch skirts in wide stances and robes in `sit`, `weary` and `lie`.
- The dance travels sideways at `vanims.SIDE_SPEED`, and Tribe plays it at `ring speed / side speed`. Change both
  together.
- 2D art comes from GPT image, never painted in code. Characters come from Meshy (2026-11-07).
