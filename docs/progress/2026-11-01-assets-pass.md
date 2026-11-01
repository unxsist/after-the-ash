# Assets pass 1: everything looks better

A day spent only on assets: the villagers, the village and its props, vegetation and rocks,
terrain and coasts. Everything is Blender-scripted with GPT-image
textures, and it's all judged from the game's own camera.

![The village by day](2026-11-01-assets-pass/village_day.jpg)
*The village from the game camera: living-roofed homes with porches and annexes, a granary on stilts and a
lookout tower, family yards with fences, lanes edged with stones, a wildflower meadow, terraced fields, all
on a cliff of layered rock above the surf.*

## Play it

Same as before: download the macOS zip from the release, unzip, right-click "After the Ash.app", then
**Open**. If macOS calls it damaged, run `xattr -cr "After the Ash.app"` in Terminal and open it again. The
build is signed with the fixed signing step, and the script now checks that the program inside is complete.

## The village

![Before and after, from 95 m](2026-11-01-assets-pass/village_far_before_after.jpg)
![Before and after, the plaza](2026-11-01-assets-pass/village_plaza_before_after.jpg)

- **Homes:** three new types (double dome, annex, porch), so the village is no longer twelve copies of one
  dome.
- **Work buildings:** a granary on stilts, a storehouse, a drying shelter, a lookout tower, a potter's yard,
  a weaver's shed. The well got a roof, and the plaza got carved banner posts strung with gourd lanterns.
- **Households:** every home has a worn-earth yard. Half the yards have a woven fence and gate, some a
  kitchen garden. Painted pots, ladders, tools, screens, mats, canopies and carved posts fill them, and herb
  bundles hang under every eave.
- **Ground and materials:** a wildflower meadow instead of the mown lawn, trodden lanes edged with
  fieldstones, a painted frieze on the walls, straw ends on the thatch, carved door frames.
- **Firelight:** golden instead of orange, softer at eye level, still only two real lights.

![The kit](2026-11-01-assets-pass/village_kit_a.jpg)

## The villagers

![Before and after](2026-11-01-assets-pass/villagers_lineup_before_after.jpg)
*Before (top) and after (bottom).*

- **Hands:** real hands with fingers and a thumb, posed for every action: gripping tools, opening to the sky
  in prayer, clapping in the dance.
- **Heads:** bold faces with face paint, slightly larger heads, and readable hair (braids with flowers,
  buns, top knots, headscarves, the shrine keeper's leaf crown).
- **Clothing:** layered Bloom garments (embroidered shawls, aprons, stoles, sashes), bead necklaces,
  bracelets and satchels. Four dyes and a second pattern set (stripes, block print, check, embroidery) per
  villager, so no two look alike.
- **Four new villagers:** a shrine keeper, a young gatherer, a mother carrying her baby in a sling, and a
  toddler who sits at the fire instead of dancing.
- **Dance and idles:** the dance now travels around the fire with feet planted, where before they slid.
  New "talk" and "stretch" idles.

![New villagers](2026-11-01-assets-pass/villagers_new.jpg)
![Hands](2026-11-01-assets-pass/villagers_hands.jpg)

## Terrain and coasts

![A rocky shore, before and after](2026-11-01-assets-pass/terrain_rockshore.jpg)
*Before and after (the after shot was taken without vegetation and village).*

![The coast in the game](2026-11-01-assets-pass/coast_low.jpg)

- **Cliffs:** real rock layers that stay level all around the planet, with ledges, joints and stains, moss
  on the ledges where there's life and ash where there isn't.
- **Coasts:**
  - shore bands measured from the waterline, so they stay the same width on steep and flat coasts
  - dry sand, a wet band and a wrack line, shingle, rock platforms with tide pools, wet rock with weed
  - water washing up the beach and draining back
  - swells that steepen over the shallows and break into foam lines
  - turquoise shoals
- **Ash plains:** dunes shaped by a steady wind, crusted pans, dried watercourses, burn scars and wind
  streaks.
- **Ground textures:** a 17-layer set, with 8 new layers (cliff strata, wet sand, shingle, tide rock, mud,
  leaf litter, flowering meadow, burn scar) plus wind-rippled ash. Textures blend across three scales with
  distance, so mid and high views keep detail without repeating tiles.

![Dead shore](2026-11-01-assets-pass/terrain_deadshore.jpg)

## Vegetation and rocks

![The new vegetation](2026-11-01-assets-pass/veg_gallery.jpg)

- **24 new kinds:**
  - **Trees:** a giant oak (19 m, with huge roots), a weeping willow with swaying curtains, a three-stemmed
    olive, a birch clump, and a rebuilt oak that forks low into limbs.
  - **Small plants:** golden broom, reeds and cattails, tall seeding grass, wildflower drifts, moss
    cushions.
  - **Dead-ash flora:** a charred stump, a bleached snag, a dead shrub, a fallen log, and three new crystal
    shapes.
  - **Rocks:** sea stacks, ledges, sea-worn boulders, outcrops and mossy boulders, all sculpted and baked,
    plus scree and pebbles. The old boulders were re-sculpted too.
- **Roots and bark:** roots and flared trunks on every tree, and new barks.
- **Where they grow:** each kind follows its own rule, so the land reads like an ecosystem:
  - willows and reeds by water, olives and broom on drier ground, birches as the first trees on new land
  - giant oaks only on long-living ground, about 30 m apart
  - sea stacks in the shallows, ledges on cliffs, scree at their feet, outcrops on ridges
- **Distant trees:** lighter versions from about 170 m. They keep wind, growth and seasons, and make mid
  and high views cheaper.
- **Autumn by species:** russet oak, copper beech, gold birch and willow, red cherry.

![Autumn](2026-11-01-assets-pass/village_autumn.jpg)
![Rocks](2026-11-01-assets-pass/veg_rocks.jpg)

## Everything together

![Golden hour](2026-11-01-assets-pass/village_gold.jpg)
![Dusk at the fire](2026-11-01-assets-pass/plaza_dusk.jpg)
![The second oasis](2026-11-01-assets-pass/wild_low.jpg)
*The second oasis, a wild one with no village, among layered cliffs.*

## Known issues

- **Most new plants show up later.** The village clears and fills most of the first oasis, so most new
  species appear as you green the world and on the other oases.
- **Ash plains:** they can look dark and brownish in low sun. The last terrain tweak (paler ash) hasn't been
  checked on screen yet.
- **Dancers in screenshots:** dusk shots still blur the dancing villagers. In the game they're smooth.
- **Performance is untested on a real GPU.** Draw calls roughly doubled (more kinds, near and far versions
  of each tree) and there are about 15% more triangles near the village. Distant views got cheaper. There are knobs to turn if it's slow.
- **Close up:** face textures only cover the front of villagers' heads, and aprons are paper-thin seen from
  the side.
- **Repo size:** one terrain texture file is 54 MB, so GitHub suggests Git LFS. Not urgent.

## Next

Some candidates:
- Check performance on the Mac.
- Fix the ash plains and the dusk firelight bloom.
- Start on the gameplay loop, or the second elemental tribe.
