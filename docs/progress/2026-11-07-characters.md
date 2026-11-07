# New villagers: real people from Meshy

The villagers looked like eggheads: lofted Blender shapes with heads a third bigger than life. Every villager is now a **Meshy model** made from the concept sheets (`art/inbox/chars/`), with
realistic proportions. Each one plays every villager clip on the old skeleton, so the crowd, the missions, the fades
and the props all keep working. The checks were rendered on an RX 9070 XT at 2560x1440.

![The crowd against the concept sheets](2026-11-07-characters/lineup_crowd.jpg)
![The named villagers against the concept sheets](2026-11-07-characters/lineup_named.jpg)
![Faces](2026-11-07-characters/faces.jpg)

## What's new

- **Eleven Meshy characters**: the man, woman, boy, girl, elder man and elder woman for the crowd, plus Keeper Ilu,
  Elder Oru, Mimi, Sela and **Nahla**, who now has her own model.
  - Heights: man 1.76 m, woman 1.66, elder man 1.71, elder woman 1.58, boy 1.33, girl 1.27, toddler 0.86. Liora is 1.70.
  - Toddlers are the boy, made small.
  - Keepers wear the elder woman in undyed cream. Gatherers and mothers are the woman in other colours, playing their
    own clips. The mother no longer carries a baby, because the Meshy woman has no sling.
- **Variety**: each crowd archetype has 3 or 4 colour layers. The layers recolour its garments (the Bloom olive, the rust
  trousers, the elder's orange scarf, the girl's yellow dress) and keep their weave and patterns. Each person gets one
  layer, plus a slight skin and hair tone.
  - Noa and Rii, Nahla's children, wear the Tide's faded indigo (`Crowd.TIDE_LAYER`).
- **Close-up quality**: the full colour and normal maps (2048), soft light on skin, sheen on cloth, ambient occlusion,
  and smooth normals.
  - Meshy's own normals leave the low-poly arms and legs flat-shaded, so they're rebuilt.
- **Everything the old people did still works**:
  - all 17 clips and the idle variants;
  - tools and loads: the axe, hoe, mallet and stake, the pole or thatch, baskets, jars and wood;
  - staffs for the elders, Ilu and Oru;
  - passing away (the glow and the dissolve), weariness, arrival shimmers, the dusk and night light, and the far
    readability boost.
- **Robes and skirts** are weighted across both legs, so they don't tear between the knees.
  - Sleeves, shawls and Oru's mantle follow the arms.
  - Kneeling, sitting and lying bodies rest on the ground, and hems fold out on it instead of sinking in.

![The clips: walk, run, dance, pray, farm, build, cheer, lie](2026-11-07-characters/clips.jpg)
![Hands on tools; cloth with raised arms](2026-11-07-characters/hands_cloth.jpg)

## From the game cameras

![The plaza at dusk, before and after](2026-11-07-characters/before_after_plaza_dusk.jpg)
![At the fire, before and after](2026-11-07-characters/plaza_dusk_crop.jpg)
![The village by day, before and after](2026-11-07-characters/before_after_village_day.jpg)
![The plaza at night, before and after](2026-11-07-characters/before_after_plaza_night.jpg)
![200 people at the village](2026-11-07-characters/village_200.jpg)

## Performance

These are measured on an RX 9070 XT with 200 people, the High preset at 2560x1440. The crowd's cost is the frame time with
the tribe minus the frame time without it (`perf_matrix`, toggle `notribe`).

| View | Old villagers | New villagers |
|---|---|---|
| village, 10:00 | 2.1 ms | 1.9 ms |
| plaza, dusk (the fire's shadows) | 2.5 ms | 1.9 ms |
| plaza, 10:00 | 1.7 ms | 1.5 ms |
| village, dusk | 1.5 ms | 1.5 ms |
| village-far | 1.0 ms | 0.9 ms |

How the new crowd stays at the old cost:

- **Three distance bands.** On High, people within 18 m use the full model (15k triangles, 21k for the named
  villagers). Out to 45 m they use a fifth of that. Beyond 45 m they use about 1k triangles.
- **Every shadow comes from the 1k-triangle version.** Each shadow cascade, and the fire's light, draws the whole
  crowd again.
- **Bones instead of vertices.** The VAT stores each bone's motion instead of every vertex's. So the textures are
  about 39 MB for all fifteen variants, against 144 MB for the old ones.

## Known weak spots

- **Hands**: Meshy makes mitten hands. They curl only to a hook round a tool, because a full fist crumpled them. Up
  close, the man's hand on the hoe still shows a small pale fold.
- **Robes when sitting or lying**: Ilu's and Oru's robes crumple in `sit`, `weary` and `lie`. It's fine from the game
  cameras, but not pretty up close.
- **Skirts in wide stances**: the dance's wide squat pulls the woman's skirt into a V between the knees.
- **Hand flips**: one hand flips in `pray` and `dance`, and one forearm in `stretch`. Each is a twitch of a single
  frame (about 1/30 s).
- **Facets**: Meshy's 15k-triangle bodies still show some polygon edges on silhouettes up close: hair, shoulders.
- **Mimi** looks a little serious next to her laughing concept.

## Tests

- **Headless**: `compile_check`, `mission_logic_test` (66 checks), `dialogue_test`,
  `magic_test --mode=logic`, `heroine_move_test`, `people_test` and `tribe_test --flat` all pass.
- **On a real GPU**: `mission_test --realtime --chain` passes. The First Rain completes at 428 s, Roots Against the Wind at
  944 s, with the newcomers walking in and the new home built. The tribe line-ups and `villagers_v3_test` sheets
  (now with a sheet of the named five) render cleanly.

## Meshy

- 11 image-to-3D tasks and 11 rigs. No model needed the regeneration.
- The pipeline:
  - `tools/meshy.py make` builds the model and its rig.
  - `art/blender/villagers/meshy_villager.py` builds the villager assets.
  - `art/blender/villagers/README.md` has the details.
