# Milestone 6: the tribe lives

The core loop, plus feel and polish. Liora starts with a
handful of people. Heal the land and they follow: they build homes on green ground near water, plant
fields, have children, and their prayers become your mana. Neglect them and they grow thirsty, plead, and
in the end fade away. Casting feels bigger, the camera is smoother, the hitches seen on the Mac are measured and fixed, and the game saves.

![The village at the start, and after 25 new homes](2026-11-02-the-tribe-lives/village_start.jpg)
![The village after 25 new homes](2026-11-02-the-tribe-lives/village_grown.jpg)
*The same island at the start (6 homes around the plaza), and after the tribe has built 25 more homes and
their fields on land Liora healed.*

![The start, in the game](2026-11-02-the-tribe-lives/village_game.jpg)
*The start, from the game camera: 6 homes round the plaza, the shrine's blossom tree, two terraced fields
and a granary. Liora's glyph marks her, and the Totems group hangs at the end of the spell bar.*

## Play it

Download the macOS zip from the release, unzip it, right-click "After the Ash.app" and choose **Open** (if
macOS calls it damaged: `xattr -cr "After the Ash.app"` in Terminal). The First Rain still starts after
**Begin**; once it's done, the world is yours to grow.

| Action | Control |
|---|---|
| Walk Liora | Click the land |
| Choose a spell, cast | 1–5, then click the land |
| Totems and Call to Prayer | 6–8 |
| Find Liora | Click her portrait at the screen edge, **F** follows her, **Home** jumps to her |
| Move, turn and tilt | Drag to move, right-drag to turn and tilt, scroll to descend; Q / E turn, Z / X tilt |
| Pause, settings, controls | Esc |
| Frame timing (for stutters) | **F9** |

## The tribe

- **A small start:** 25 people instead of 140. Each one has a Bloom name (Tosa, Orami, Lumiri, Hanalu…),
  an age, a home, and needs: water, food and shelter.
- **Growth:**
  - With water, food and room to spare, children are born ("A child is born: Tamsu"), and they grow up
    over a few game days.
  - When the homes are full, the tribe builds a new one. When food runs short, they lay out a new field.
- **Real loss, slow and with warnings** (a game day is 8 minutes):
  - In a drought the wells run dry within about a day. Thirsty people walk slower and sit wearily, greyed.
  - Hover over them and you see "Old Maro · thirsty".
  - Warnings and pleas come next ("Liora! The wells give only dust. Call the rain, before the little ones
    weaken."), then the Elder asks you for rain.
  - After two or three days of real need, the weakest lie down, glow, and rise as petals and light.
- **If everyone is gone:** a handful of wanderers walk in out of the ash to Liora. Never a game over in
  World 1.
- **Reactions:** they cheer at your miracles, gather to watch Liora cast, run from lava, look up at the
  rain, and dance in the first rain after a drought.
- **The HUD** now shows water, food and free homes. Each turns ember when it runs short, and hovering
  explains why.

| | |
|---|---|
| ![Plenty](2026-11-02-the-tribe-lives/hud_plenty.jpg) | ![Drought](2026-11-02-the-tribe-lives/hud_dry.jpg) |
| A tribe with plenty | The wells are dry: 20 are thirsty |

![Fading away](2026-11-02-the-tribe-lives/fade.jpg)
*When someone passes: they lie down, glow warm in their own colours, then break into petals and light.*

## The village grows

- **The start:** the plaza and fire, the shrine, 6 homes, the well, a granary and two small terraced
  fields. The rest of the village arrives as the tribe grows.
- **Where they build:** the people choose plots themselves: green, flat, near water, close to the village.
  A **Build Here** totem steers them.
- **How they build:** homes go up in visible stages (staked plot, pole frame, walls, living roof) with
  pole stacks, a scaffold, a thatch pile and a small cooking fire. Builders hammer stakes and carry poles
  and thatch on their shoulders. Fields are staked, tilled, sown, then grow.
- **Hamlets:** past 18 homes, or near a far build totem, a hamlet forms with its own small fire and a
  lane back to the village.
- **Room on this island:** it holds about 31 homes, roughly 100 people. Growing beyond that needs more
  healed land.

| | |
|---|---|
| ![Building](2026-11-02-the-tribe-lives/building.jpg) | ![A hamlet](2026-11-02-the-tribe-lives/hamlet.jpg) |
| A home going up (the pole frame), next to a finished one and a new field | A hamlet on the next headland, with its own fire |

## Worship becomes mana

- **Motes of light:** they rise from people praying at dawn, dancing at dusk, or kneeling at a prayer
  totem, and stream in soft arcs into Liora's staff. Worship near Liora is stronger.
- **Where mana comes from:** worship is now the main source, and the living world only a trickle. During
  The First Rain the echo lends Liora a steady stream of its own.
- **The mana orb** shimmers as mana flows in. Hover over it to see where it comes from.
- **Totems** (keys 6–8):
  - **Prayer Totem:** people stop there to pray during the day.
  - **Build Here:** steers new homes and fields.
  - **Call to Prayer:** everyone drops their work and gathers to pray, for a big surge of mana. No work
    gets done meanwhile, and it has a cooldown.

![Dusk worship in the game](2026-11-02-the-tribe-lives/dusk_worship.jpg)
*Dusk in the game: the tribe dances round the fire, and their devotion streams across the plaza as motes
of light into Liora's staff (right).*

![Motes](2026-11-02-the-tribe-lives/motes.jpg)
![The Totems group on the bar](2026-11-02-the-tribe-lives/totems_bar.jpg)

## Casting feels bigger

- **Before the cast:** a glyph of light opens under Liora, leaves and light swirl up, her staff's ember
  swells and a tone rises. Bigger spells gather longer.
- **The flight:** a brighter beam with two threads of light braided around it, shedding leaves, droplets
  or embers.
- **Impact:** a flash, a ripple across the ground, dust, a glow that lingers, and a camera shake scaled to
  the spell.
- **Each spell has its own moment:**
  - Rain: clouds gather before the rain falls.
  - Spring: a water jet bursts up.
  - Seed: the ground bursts into green.
  - Uplift: glowing cracks tear open.
  - Volcano: a rumble and a glow in the ground for four seconds before it erupts.
- **Sound:** 21 new sounds.

![Volcano](2026-11-02-the-tribe-lives/volcano.jpg)
![Rain](2026-11-02-the-tribe-lives/rain.jpg)

## The Mac hitches, camera and saving

- **Hitches:** measured on the dev machine with the same scripted session before and after. The worst
  frame went from 100 ms to 13 ms, and no frame now takes longer than 16 ms (there were 2).
  - **The regular hitch:** the world's refresh every 2 seconds re-checked the whole planet and converted 6
    MB of heights on the main thread. Now only changed places are checked, and the heavy work runs on
    background threads.
  - **Camera hitches:** terrain detail changes are spread over frames, and every plant, the village and
    the sacred site are drawn once behind the loading screen, so their shaders are ready before you play.
  - **Cast hitches:** the first rain shower cost 90 ms and the first eruption 37 ms, because their effects
    were rebuilt the first time. Now they're kept ready, at 3–4 ms.
  - **F9** shows frame timing, and slow frames are written to a log. The log is `perf.log` in the game's user folder.
- **Camera:** drag to move (it glides on after you let go), right-drag to turn and tilt, keys ease in and
  out. The bumping over mountains is smoother still. Edge panning is a setting.
- **Saving:**
  - The game saves every 4 minutes and when you quit, and **Continue** on the title brings everything
    back: the world, the tribe, the village, mana and the mission.
  - **New Journey** asks before it overwrites your save.

| | |
|---|---|
| ![Continue](2026-11-02-the-tribe-lives/continue.jpg) | ![Controls](2026-11-02-the-tribe-lives/controls.jpg) |
| Continue: saved rivers and lava, back in place | The controls page |

## Checked

The First Rain plays to the end on this build: an automatic playthrough finished all 8 steps in 7 game
minutes. The headless tests pass too:
- the people scenarios: plenty, drought, rain, wipe-out, and saving
- 44 checks on the magic
- the dialogue, the HUD and the menus

## Known issues

- **Balance is a first guess:** how fast people get thirsty, how much food a field gives, how much mana
  prayer brings.
- **Growing to 40 people** takes about 75 minutes of play, because homes take a while to build.
- **Untested on the Mac:** performance is better on the dev machine, but Metal's side can't be timed
  here. F9 and `perf.log` will tell.
- **From high up**, the motes and the fading are small. It's easy to make them stronger.
- **Fleeing** villagers run in a straight line, and can run toward the water.
- **Leftover errors:** quitting prints harmless errors as the world's textures are freed.
