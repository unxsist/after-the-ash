# The premium asset pass, rolled out: a village and a wild that belong together

The rollout took the five pilots' recipes to every kind of asset in the world: every home and work building, the props
and totems, the sacred site and every rock, the trees, bushes, ground cover and the dead trees on the ash, and the deer,
birds, butterflies and fish. After each of its two waves the game was judged by day and at dusk, every check was run and the frame time measured.
**Most assets are now good and none is premium yet**, but the world reads as one place, it costs no more GPU time, and
the village draws a third fewer calls from afar. Rendered on an RX 9070 XT at 2560x1440. In each pair, left is the
game before the premium pass started (2026-11-07) and right is now.

![The village by day](2026-11-08-premium-rollout/pass_village_day.jpg)
![The village at dusk](2026-11-08-premium-rollout/pass_village_dusk.jpg)
![The plaza at dusk](2026-11-08-premium-rollout/pass_plaza_dusk.jpg)
![The village from afar](2026-11-08-premium-rollout/pass_village_far.jpg)
![The sacred site](2026-11-08-premium-rollout/pass_site.jpg)

## What's new

### Homes and buildings (good)
![Smoke over the village](2026-11-08-premium-rollout/buildings_w2b_smoke_village_11.jpg)

- **Every home**, the hall, the storehouse, the granary, drying shelter, weaver's shed, potter's yard, lookout tower,
  shrine, well, canopy, screens and fences are on one builder: thick ragged straw eaves under living sod caps, painted
  daub panels, lashed timber, with every building stage.
- **Far versions** for all of them, with a switch you can't see.
- **Smoke rises from every home again.** It had wind but no lift, so it spread out too thin to see; that was broken
  before this pass too.
- **Still short:** the middle of a straight roof reads as a smooth board from above, the double hut's roof valley, the
  flower cards up close, and the hall is heavy (19.6k triangles).

### Props and totems (good)
![The new prayer totem](2026-11-08-premium-rollout/props_totem_front_day.jpg)
![The gate totems, the well and the yards](2026-11-08-premium-rollout/props_gate_totems.jpg)
![Gathered round the fire at dusk](2026-11-08-premium-rollout/props_w2_fire_gathering_dusk.jpg)

- **The prayer totem** has a dignified carved face in deep relief and looks good from behind, so it no longer has to
  turn towards the camera. The gate totems have two faces of their own, a grandfather and a young mother, with closed
  eyes (they stared before).
- The pottery, baskets, lanterns, fire ring, benches and wood props are the closest to premium up close.
- **Two bugs fixed:** the yard props had never been placed, and some villagers sat in the fire.
- **Still short:** the yard props mostly hide under the eaves from the game camera, and one planter overlaps in the
  grown village.

### Stone and rock (good; the outcrop isn't)
![A boulder up close](2026-11-08-premium-rollout/stone_boulder_close.jpg)
![The head's crystals by day, at dusk and at night](2026-11-08-premium-rollout/stone_w2b_site_head_crystals_day_dusk_night.jpg)

- Boulders are rounded and weathered now, with no cut-block faces, and so is every other rock: the crag, ledges, sea
  stacks, sea boulders, scree and pebbles.
- The ring, the dais and the fallen god's head share one stone, and the head is painted from its concept.
- The ash crystals read as crystal and glow at dusk.
- **Still short:** the outcrop's face up close is a narrow wedge, the back of the head's hair looks like a clam shell,
  and the crystals look frosted rather than clear.

### Trees and plants (good, with the old trees kept where they won)
![The oak: the old one, the first pilot and now, by day and at dusk](2026-11-08-premium-rollout/vegetation_1b_oak_game_day_dusk.jpg)
![The ash land: the old dead trees and the new charred ones](2026-11-08-premium-rollout/vegetation_w2_ash_trees_ashlow_day.jpg)

- **The oak** is no longer a bonsai and no longer lime.
- **The ash land** has charred dead trees, stumps and logs instead of grey sticks: the biggest visible change of the
  rollout.
- Bushes, ground cover, broom and the giant oak are calmer against the grass; each wildflower drift is one colour.
- **The beech, blossom, birch, olive, willow and conifers keep their old trees.** Every rebuild of them looked worse
  than the old one in the game, so the oak's crown recipe isn't right for them; they need their own approach.

### Wildlife (good)
![The doe from behind: the pilot (left) and now](2026-11-08-premium-rollout/fauna_pair_doe_rear.jpg)
![The stag](2026-11-08-premium-rollout/fauna_w2_pair_stag_quarters.jpg)
![A kestrel's wingbeat, 12 frames: the first wave (top) and now, with jointed wings](2026-11-08-premium-rollout/fauna_w2_pair_bird_kestrel.jpg)

- The doe, stag and fawn have real eyes and noses, a better view from behind, and a natural colour at low sun and from
  afar (they were pink, then orange). Herds are seeded, so one is reliably in view from the village.
- Birds have jointed wings; butterflies and fish have new atlases. All were judged moving, not from stills.
- **Still short:** no fur on the deer's outline, and birds and butterflies are specks from the game's cameras.

## Performance

GPU time per frame on the RX 9070 XT at 2560x1440 (idle GPU, mean of two runs), before the premium pass and now:

| View | High: before → now (ms) | High fps | Ultra: before → now (ms) | Ultra fps |
|---|---:|---:|---:|---:|
| village, day | 5.86 → 5.79 | 158 | 7.89 → 7.72 | 121 |
| village, dusk | 6.70 → 6.64 | 139 | 8.96 → 8.77 | 107 |
| village-far | 7.38 → 7.22 | 129 | 9.49 → 9.26 | 101 |
| plaza | 5.95 → 5.97 | 154 | 7.79 → 7.81 | 120 |
| sacred site | 6.32 → 6.38 | 146 | 7.95 → 7.89 | 119 |
| low | 6.12 → 6.14 | 151 | 7.93 → 7.87 | 119 |

Far meshes, batching and triangle cuts paid for the richer assets: from afar the village draws 1433 calls, down from
2157. A startup flood of 116 shader errors in a full village is gone (a bigger instance-uniform buffer).

All checks pass on `main`: the compile check, camera, mission logic (66 of 66), the opening (27 of 27), Liora's
movement, magic, and the village and grown-village builds.

## Not tested

Medium, Low and the Mac (Metal) weren't run, and nobody listened to the audio.

## What's next

The open problems, in order: the outcrop's face; straight straw roofs; fur on the deer's outline; a new approach for the
other trees (beech, blossom, birch, olive, willow, conifers); the oak reads as one mass from the game camera; the head's
hair and the crystals; faceted dead trees up close; yard props under the eaves; the hall's triangle count.

