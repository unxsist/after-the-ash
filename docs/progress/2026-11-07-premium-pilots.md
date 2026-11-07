# The premium asset pass: a new Blender workflow and five pilots

The aim: everything should look premium. This report covers a new way of working in Blender and the first five assets rebuilt with it: one hero asset per kind (a hut, the pottery and carved props, stones, trees, deer). They're in
the game now. **They're better than what they replaced, but none is premium yet**, and the rollout to everything else comes next, starting with their weak spots. Everything was rendered on an RX 9070 XT at 2560x1440.

![The village from the game camera: before (left) and after (right)](2026-11-07-premium-pilots/village_day.jpg)
![The plaza at dusk: before and after](2026-11-07-premium-pilots/plaza_dusk.jpg)

## What makes an asset look premium

What makes the difference:
- Seeded generators on a library of good modelling tools (lathe, sweep, planar cuts, SDF sculpting, chipped edges,
  bevels with weighted normals), not one-off scripts.
- A part plan with sizes, and a scripted geometry report that catches floating parts, wrong scale and broken symmetry.
- A fixed render rig: clay, silhouette, true in-game pixel size and value views.
- Critique against a GPT-image concept, side by side, and a stop after 2-3 rounds.
- Surfaces from bakes of real geometry (normal, AO, curvature) plus processed GPT-image swatches and trim sheets.
- At this game's camera, "premium" is big shapes, value grouping and grounding. Detail under 10-20 cm belongs in normal
  maps.

## The workflow (phase 1)

The tools came first: `art/blender/lib/` (modelling tools, geometry report, render rig, bakes, UVs,
export), texture tools, asset templates, a Godot `asset_view` scene, and a checklist every asset follows. They were proved on a test jar: a deliberately bad jar fails 8 checks and the good one
passes, and 27 of 27 library tests pass.

## The five pilots (phase 2)

One hero asset per kind went through the whole workflow, with one round of fixes after review.

### Buildings: the medium hut (good)
![The medium hut from the game camera: before and after](2026-11-07-premium-pilots/hut.jpg)
![Its door and wall up close](2026-11-07-premium-pilots/hut_close.jpg)

A golden straw eave with a hanging fringe under the living sod cap, painted daub panels, lashed timber posts, tied-back
linen curtains, hanging gourds, and every building stage. It's the strongest pilot.
**Still short:** the cap's moss reads as broccoli and is too saturated, a row of grass darts at the sod line, the painted
panels look stamped on, and the straw shows bands from the door.

### Props: the pottery, basket, lantern and totem (good; the totem isn't)
![The jar, basket, lantern post and prayer totem](2026-11-07-premium-pilots/props.jpg)

Real slip paint on fired clay, a flower basket, a teardrop gourd lantern that glows at night, on two baked texture pages.
The old totem and lantern rendered black after the first bake; that's fixed.
**Still short:** the totem is a cartoon tiki (it gets a new face and crown first in the rollout), and the jar's lip is
thick.

### Stone: the standing stones, boulder and outcrop (good; the outcrop isn't)
![The sacred site: before and after](2026-11-07-premium-pilots/site.jpg)

The ring is now one pale set of carved stones that belongs in the ash. Scatter lays the outcrops along the slopes.
**Still short:** the boulder reads as a pale cut block from the game camera, and the outcrop's few broad plates don't
convince from the side. Painting the fallen god's head from a concept was tested: it registers almost perfectly
(silhouette match 0.998), but needs more views before it can replace the head.

### Vegetation: the oak and round bush (good)
![The oak at 26 m: before and after](2026-11-07-premium-pilots/oak.jpg)

Crowns built from big readable masses over a solid body, a real trunk, shadow-only stand-ins, and a per-plant hand-over
between near and far versions. They cost fewer triangles than before. Wind doesn't smear under FSR 2 or TAA.
**Still short:** the oak reads as a bonsai (tiers of separate pads on bare limbs). That is ruled out for every other tree: crowns are a few big merged masses hiding the limbs, and no other tree rolls out until the oak passes. The bushes
are too lime against the grass.

### Fauna: the deer (not yet, but a big step)
![A doe: before and after](2026-11-07-premium-pilots/deer.jpg)
![The stag and the fawn](2026-11-07-premium-pilots/stag_fawn.jpg)

A doe, stag and fawn with real proportions and a painted coat, six clips (walk, graze, flee and more), herds that live
in the village meadows, and fright when Liora comes near or a volcano erupts.
**Still short:** the rump from behind, a hot orange coat at low sun, the stag is the doe's frame made deeper, and herds
aren't always in view.

## Performance

No measurable cost. GPU time per frame on the RX 9070 XT at 2560x1440, before and after, on an idle GPU:

| View | High: before → after (ms) | High fps | Ultra: before → after (ms) | Ultra fps |
|---|---:|---:|---:|---:|
| village, day | 5.86 → 5.82 | 157 | 7.89 → 7.84 | 119 |
| village, dusk | 6.70 → 6.70 | 138 | 8.96 → 8.93 | 105 |
| village-far | 7.38 → 7.33 | 127 | 9.49 → 9.34 | 101 |
| plaza | 5.95 → 5.93 | 155 | 7.79 → 7.74 | 121 |
| sacred site | 6.32 → 6.31 | 147 | 7.95 → 7.87 | 119 |
| low | 6.12 → 6.14 | 151 | 7.93 → 7.91 | 118 |

All checks pass on `main` (compile check, camera, mission logic 66 of 66, the opening 27 of 27, Liora's movement,
magic, the village builds).

## What's next

The rollout comes next. First the
pilots' weak spots (the totem's face, the oak's crown, the boulder and outcrop, the deer's rump and colour, the hut's
moss and fringe), then every other hut and building, prop, stone, rock, tree, plant, the birds, butterflies and fish.
Every wave is reviewed in the merged game, by day and at dusk, and anything that moves is judged in motion.
