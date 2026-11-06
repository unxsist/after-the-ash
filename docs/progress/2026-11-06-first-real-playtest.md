# The first real playtest, on a gaming PC

Until now every picture of this game came from a software renderer on a machine without a graphics card, and one screenshot took 20 minutes. On a gaming PC (RX 9070 XT) the same screenshot takes half a second. The game was played there through scripted runs, the real frame times were measured, and then everything that looked wrong on a real GPU got a quality pass.

![The village, before and after](2026-11-06-first-real-playtest/ba_village_day.jpg)
*The village on High at 1440p, before (left) and after (right). The sea's "cracked glass" web is gone, and the
shallows have real caustics now.*

## Play it

Download the Windows zip from the release, unzip it and run `AfterTheAsh.exe`. On High at 1440p it now runs
at 110–330 fps on that card.

There's a new **Anti-aliasing** row in Settings → Display, to compare FSR 2 and TAA while playing.

## Performance on the RX 9070 XT, at 2560x1440

Frame time in ms, before → after the pass:

| View | Low | Medium | High | Ultra |
|---|---|---|---|---|
| Village, day | 4.3 → 3.1 | 7.5 → 4.2 | 9.7 → **5.7** | 12.4 → 7.5 |
| Village, dusk | 4.9 → 3.6 | 8.4 → 5.7 | 10.5 → **6.6** | 13.9 → 9.0 |
| Village from farther, day | 5.7 → 5.1 | 9.4 → 6.0 | 11.6 → **7.8** | 15.2 → 10.1 |
| High up, day | 3.7 → 3.5 | 5.5 → 5.3 | 6.3 → 5.5 | 7.4 → 6.3 |
| Ground, day | 4.0 → 3.5 | 6.2 → 5.4 | 7.4 → 5.8 | 9.6 → 7.3 |
| Low, day | 4.3 → 3.7 | 6.9 → 5.6 | 8.7 → 6.3 | 10.5 → 8.1 |
| Orbit | 2.8 → 2.8 | 4.9 → 2.7 | 5.0 → 3.0 | 4.9 → 3.2 |

- **High:** 129 fps or more in every view measured, except the farther village view at night (110 fps).
- **Ultra:** never drops below 79 fps.
- **The target:** High should hold 60 fps on a mid-range card, about half of this one, so about 120 fps here. That is met nearly everywhere.

**Where the time went:**
- **The terrain was drawn twice per frame.** The depth prepass ran the whole ground shader: about 2 ms, a fifth
  of the frame.
- **The village's lawn was transparent.** It's split now, with an opaque inner part.

## What was wrong, and what changed

**Water:**
- **The sea's shallows looked like cracked glass:** a bright cyan web, seen from every camera. They now have
  soft caustics, and the shore foam is fixed the same way.
- **The sea blew out to white at low sun,** including at the hour the game starts. It's fixed in the morning;
  around 18:00 it's still a flat pink sheet.
- **Brooks grew white comma-shaped swirls.** They now read as streaked running water, with spray where a stream
  falls.
- Swells far out at sea, and a softer sun glint.

**Lava, steam and smoke:**
- Fresh lava was a flat, bleached peach sheet. It now keeps its colour, with thin glowing cracks and hot
  channels.
- Gentler steam plumes, and the volcano's smoke no longer looks like a hard black blob.

**Sky and light:**
- Clouds have more shape, and no longer show a mesh pattern or burnt-white tops.
- The valley mist ends at the line between day and night, and stays off open water.
- The light no longer dips after sunset.
- The neon-green aurora arc from orbit is gone.

**Seasons:** winter and spring now show on the land; before, both looked like summer.

**Anti-aliasing:** FSR 2 flickered on a still camera, with 8.5% of pixels changing. Lighter sharpening brings
that to 3.1%; TAA is about 0.4%.

**Smaller fixes:**
- Depth of field is gone: it blurred every cloud and turned stars into discs.
- No more brown dust from Uplift lying on the sea, gold dots floating over the land, white outlines on coasts
  from high up, or grey fog filling the top of the view in a storm.

**Windows' fallback renderer (D3D12):** the world simulation didn't run on it at all. Water, erosion, lava,
ecology and spell brushes all failed to compile. Anyone whose PC fell back to D3D12 would have had a dead world.
It's fixed.

| | |
|---|---|
| ![Lava, before and after](2026-11-06-first-real-playtest/ba_volcano.jpg) | ![Lava meets the sea](2026-11-06-first-real-playtest/ba_lava_shore.jpg) |
| Lava keeps its colour and gets thin glowing cracks | Lava at the shore |
| ![A spring's brook](2026-11-06-first-real-playtest/ba_spring.jpg) | ![Morning](2026-11-06-first-real-playtest/ba_morning.jpg) |
| A spring's brook: streaks instead of white swirls | Morning: the sea is no longer a white mirror |
| ![Winter](2026-11-06-first-real-playtest/ba_winter.jpg) | ![Orbit](2026-11-06-first-real-playtest/ba_orbit.jpg) |
| Winter now shows on the land | From orbit: no more neon arc |

![FSR 2 flicker, before and after](2026-11-06-first-real-playtest/ba_shimmer_heat.jpg)
*Flicker heat map on a still camera: every lit pixel changed between frames.*

## What works well

- **The First Rain**, played in real time at 1440p, completes with no errors at about 105 fps. The markers,
  objectives, dialogue and hints all read clearly.
- **The awakening** is a highlight.
- **The village** at dusk and at night, with its lanterns and fire.
- **Every spell** casts and changes the world, and the aim area follows the ground.
- **The camera** flies from the ground to orbit and over the poles with no flips.
- **Saving and Continue** work.

| | |
|---|---|
| ![The awakening](2026-11-06-first-real-playtest/mission_awakening.jpg) | ![Dusk in the village](2026-11-06-first-real-playtest/high_village_dusk.jpg) |
| The awakening | The village at dusk |

## Fixed afterwards

- **The sacred site could move after Continue.** Its hill wasn't saved: it was picked again from the land as it
  was when you saved, and that could be a different hill. It's saved now.
- **A storm or eruption in progress ran twice after Continue.** The world brings back its own running effects
  from the save, and then the caster added the storm's rain and the volcano's lava again on top. Now the caster
  brings back only the sky and the visuals.
- **The save test** still read the player's slot after test saves moved to `dev_slot0`, so it would have checked
  the wrong save. It reads the test slot now, checks that the site stays put, and reads mana from where the
  caster keeps it.

The save round-trip test passes again. All 13 world cubemaps come back identical on the GPU, every face. The
CPU heights, the view, the clock, Liora, mana and the sacred site's hill come back too. The first run of the
test is what caught the doubled storm.

## Still open

- **On High:** the farther village view at night (110 fps), and the pink sheet on the sea around 18:00.
- **A save hitch:** a `perf.log` shows a 488 ms pause at an autosave, and a few frames with up to
  30 ms of GPU time that couldn't be reproduced.
- **Hard to see:** rain rings from the play cameras, and the dotted path to where Liora will walk.
- **Combed grass:** grass can look combed on slopes.
- **Untested here:** the Mac. The new cloud pass and the per-pixel caustics need a check there.
- **Not judged:** nobody has seen any of this in motion or heard the sound. Everything was judged from stills.

