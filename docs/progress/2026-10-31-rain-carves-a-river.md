# Milestone 2: rain carves a river

The world is alive now, and you can touch it. A painted spell bar holds five spells, and every one of
them works through the simulation instead of placing things:
- **Rain:** a storm gathers, the water runs downhill, carves channels and washes the ash away.
- **Spring:** a river finds its own way to the sea.
- **Seed:** puts life on damp, clean ground.
- **Uplift:** raises the land.
- **Volcano:** pushes up a cone, then lava burns what it touches and cools into dark new land.

Where the ground stays damp and free of ash, green spreads over the minutes that follow, and trees
grow in. Where lava passes, they wither.

![Rain](2026-10-31-rain-carves-a-river/rain.jpg)
*A Rain spell over the oasis: a slate-grey storm bank gathers over the target, and thins where you
look so you can watch the land beneath.*

## Play it

Download the macOS build from the release, unzip it, then right-click "After the Ash.app" and choose
**Open**. Press **Begin**. After the descent the spell bar appears at the bottom.

| Action | Control |
|---|---|
| Choose a spell | 1–5, or click a medallion (same key or Esc to cancel) |
| Cast | Left click on the ground (a ring shows where) |
| Cancel | Right click or Esc |
| Turn the world | Drag |
| Descend or zoom out | Scroll, or pinch on a trackpad |
| Move, turn, tilt | WASD, Q / E, R / F |
| Time faster or slower, pause | ] / [, P |
| Save a picture | F12 |

**Mana** is the glass orb on the left. It refills by itself, and faster the more of the world is
alive. So healing the land makes you stronger.

## The spells

![Spell bar](2026-10-31-rain-carves-a-river/hud.jpg)
*The spell bar: five painted medallions on a gold vine and the glass mana orb. A glowing ring shows
where the selected spell will land.*

![Tooltip](2026-10-31-rain-carves-a-river/bar_tooltip.jpg)
*Hover a medallion for its tooltip: name, elements, what it does, and its cost.*

| Spell | Elements | Cost | What happens |
|---|---|---|---|
| Rain | Tide | 25 | A dark storm cloud gathers and rains for about 20 s. The water runs downhill, carves channels and washes ash away. |
| Spring | Tide + Stone | 60 | A permanent spring (at most three). Its water carves a river to the sea. |
| Seed | Bloom | 15 | Plants life. It takes root on damp, ash-free ground and withers on dry ash. |
| Uplift | Stone | 35 | Slowly raises a broad rise. Use it to turn a river aside or lift land from the shallows. |
| Volcano | Stone + Ember | 80 | A cone rises, then erupts for about 30 s. Lava flows, burns life, steams in water and cools into basalt. |

## Rivers

![A river from a spring](2026-10-31-rain-carves-a-river/river.jpg)
*A spring on the hillside above the oasis, 30 seconds later: the water has found its way down.*

- **How it works:** the erosion simulation that shaped the world in Milestone 1 now runs live, about
  60 steps a second on the graphics card.
- **What water does:**
  - flows downhill and pools in hollows
  - picks up and drops sediment
  - scours ash away, leaving soil and damp ground behind
- **Life follows:** life spreads along the watercourses.

## Volcanoes

![Volcano](2026-10-31-rain-carves-a-river/volcano.jpg)
*Five seconds into an eruption: the cone has risen out of the hills, the first ash billows from the
summit, and lava runs down the slope with dark crust plates and glowing seams.*

![Volcano at night](2026-10-31-rain-carves-a-river/fx_volcano_night.jpg)
*An eruption at night (effects test scene).*

How lava behaves:
- It runs like thick honey, and slows as it cools.
- It crusts over in dark plates with glowing cracks, then sets into basalt: new, dark ground.
- Where it reaches water or the sea it is quenched fast, which is how a volcano builds land out
  into the sea, in billows of steam.
- It burns life and ash alike. Basalt slowly weathers back as life takes hold on it again.

## Living vegetation

| | | |
|---|---|---|
| ![](2026-10-31-rain-carves-a-river/growth_00.jpg) | ![](2026-10-31-rain-carves-a-river/growth_15.jpg) | ![](2026-10-31-rain-carves-a-river/growth_45.jpg) |
| The ash turns green | 15 s: grass and young trees | 45 s: a grove |

![Withering](2026-10-31-rain-carves-a-river/growth_wither.jpg)
*When the ground dies (here the blight returns), the trees brown and wither away.*

- **Growth:** grass appears first, bushes after about 10 seconds, and trees grow in over about 20 s.
- **Withering:** dying plants brown, thin and shrink before they disappear.
- **What grows where:**
  - grass and flowers need only a little life; trees need it established
  - fresh basalt stays bare of trees until it has weathered
  - dead trees and crystals only stand on deep ash

## Effects and sound

| | |
|---|---|
| ![](2026-10-31-rain-carves-a-river/fx_rain_ground.jpg) Rain from the ground | ![](2026-10-31-rain-carves-a-river/fx_volcano.jpg) The full smoke column |
| ![](2026-10-31-rain-carves-a-river/fx_steam.jpg) Steam where lava meets water | ![](2026-10-31-rain-carves-a-river/fx_cast.jpg) The flash of a cast |

- **Effects:** every spell has its own, built from GPT-image smoke, rain, spatter, steam and spark
  sheets and lit by the same sun as the world.
- **Sound:** casting sounds per element, rolling thunder, an eruption, hissing steam, a spring
  breaking open, plus rain, river and lava ambience that swells when you're near them (ElevenLabs).

## Fixes after the last playtest

- **Camera:** it no longer bumps over mountains. It follows a smoothed lay of the land and glides
  over ridges. In a measured fly-over, the sharpest jolts dropped from up to 34,000 m/s² to under
  300 m/s².
- **Clouds:** they no longer block the view. They fade out near the camera and part between you and
  what you're looking at (not from orbit).
- **Rock stacks:**
  - The stacks that turned with the camera are fixed. Their shader used the wrong orientation, so
    their lighting moved.
  - The stacked-slab cliffs are gone; boulders sit into slopes.
  - The ground also stopped jumping under rocks and trees as it switches detail levels.

## Known issues

- **Rivers:**
  - From high above they are still thin lines. They read best when you fly low.
  - A spring keeps carving at its source, so after many minutes it digs a deep gully.
- **Rain:** from directly above it can look like blue smudges below the cloud.
- **Speed on the Mac is untested.** The dev machine renders on a software GPU, where one second of
  simulation takes about 10 real seconds. On a real GPU it should run in real time.
- **Audio:** the levels are unheard guesses. The "denied" sound is a double knock.

## Next: Milestone 3, the tribe

The heroine shaman and her people, built in Blender. They settle, gather, farm, worship and migrate on
their own, and their worship becomes one of your sources of mana.
