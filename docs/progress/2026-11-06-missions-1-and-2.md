# The first two missions: the First Rain, revised, and Roots Against the Wind

Part of Milestone 8, built on the story in `docs/story.md`. It was built on a machine without a GPU, so nothing here has been played in real time yet. The logic was checked headless, and
the wind and the bridge were checked in one software-rendered smoke shot.
**The full autoplays of both missions still need a run on a real GPU** (see "To verify on the GPU machine" below).

## What changed

**The campaign.** The missions now run one after another.

- When the First Rain is done, its complete screen's Continue gives about 25 seconds of free play. Then Roots
  Against the Wind begins.
- After that mission, every spell is free, as before.
- The journey's place in the campaign is saved: the mission, the step, the missions done, Liora's casts and the
  places the mission picked.
- Continue restarts the saved step. The steps before it quietly re-apply their spell unlocks, with no lines,
  toasts or camera moves.
- Dev runs save to `dev_slot0`, as before.

**The First Rain, revised.**

- **"Lead the green up the slope" now needs work.** A waypoint counts only once it lives *and* one of Liora's Seed,
  Rain or Wetland casts landed near it. The spring's brook greening the slope no longer finishes the step, and
  the step is never skipped. If the brook greened it first, the echo says: "The brook found its own way down.
  Now plant the green beside it, up the slope."
- **The ring of stones needs life she caused all around it.** Each quarter of the ring on land needs life and one
  of her casts near it, and the ring as a whole needs the old threshold. So a spring placed below the ring can't
  wake the site by itself. The hint marker points at the quarter that's still missing, and a new line explains
  the rule.
- **At the awakening**, right after her name, the echo adds: "I hid something once, in a tree… I cannot remember
  which. Not yet." The echo still says her name only once.

**Mission 2: Roots Against the Wind.**

| # | Step | Objective | Spells and lines |
|---|---|---|---|
| 1 | The wind rises | (a story beat) | Oru: "The grey comes back. It always comes back." The echo: "My grief does not sleep as deeply as I do." The camera looks out at the grey front on the horizon |
| 2 | Bind the slope | Bind the slope below the fields with Rootbind (roots ≥ 0.4 around the marker) | Rootbind wakes. Sela: "the slope is crumbling!" |
| 3 | A green wall | Raise a marsh across the wind's path (60% of the band's points marsh) | Wetland wakes. The band lies 26-44 m upwind, where the ground is wettest |
| 4 | Hold through the storm | Keep the fields alive (90 s; they must keep 60% of their life) | Rain helps. "The marsh breaks the wind" when the front breaks on it. If the fields fall below 60%, the step waits until rain and seed bring them back: a soft pressure, never a fail |
| 5 | Someone on the far shore | (a story beat) | Sela sees smoke across the water. The wanderers wait there by a thin campfire smoke |
| 6 | The bridge | Grow a root bridge to the island (or "to the far shore") | Rootbind on the water. If the bridge is cast on land: "On land the roots only bind the soil…". Over wide water: "Walk out onto it, and cast again." |
| 7 | Welcome the wanderers | They walk over the bridge to the fire (the marker follows Nahla) | Nahla: "We heard the singing…", "I am Nahla, of the Tide…", "My people went away across the stars, long ago…"; Oru: "There's soup. Probably." |
| 8 | Build Here | Place a Build Here totem near the village | The Build Here totem wakes (the 9 key) |
| 9 | A new home | Raise a home for the newcomers (a progress bar) | The tribe sends builders, and the whole village speeds the work to about 70 s |
| 10 | Dusk | (a story beat) | The day runs on to 18:12 as a time-lapse, and the camera frames the fire as the tribe gathers. The echo: "You did not only heal the land, little flame. You gave them back to each other." Then Mission complete |

Uplift and Volcano stay asleep through Mission 2 and wake at its end.

**Choosing places** (`MissionPlaces`, pure functions of the world, so they're tested headless):

- **The Pale Reach** is the deadest land around the fields: the most ash and the least life, with sea not
  counting. It prefers the far side of the sacred hill, as the story has it.
- **The crossing** is found by searching a 340 m square around the village on a 2 m grid.
  - It labels the land masses and measures the open water between the village's coast and each other one.
  - An island within one bridge of the village's shore wins. Otherwise the nearest far shore is chosen. With
    nothing narrower, the island or shore may be two bridges away.
  - With no other land at all, the wanderers walk out of the Pale Reach instead, and the bridge step is skipped.
- **On seed 7** this finds a far shore 20 m across, 128 m from the oasis. The search takes 0.1 s and runs on a
  worker thread.

## The ash wind

`src/sim/ash_wind.gd` drives it, `WorldSim.Brush.ASH_WIND` in `brush.glsl` applies it to the world, and
`SpellPhysics.ASH_WIND` holds the numbers.

- **The front** is an ellipse 68 m across its path and half as deep. It moves along a great circle from the Pale
  Reach (100 m out) to 32 m past the fields. It covers that 132 m in 90 game seconds, about 1.5 m/s.
  - Its centre and its travel direction update every frame.
  - It follows the simulation clock, so it keeps pace with the ash it lays on a slow machine.
  - WorldSim doesn't save it. On Continue, the mission starts the storm step again.
- **What it does** (each rate per simulated second, at full strength, at the front's core):

  | Effect | Rate |
  |---|---|
  | Ash added | 0.004 × exposure × (1 − 0.6 × life) |
  | Young growth wilted | 0.004 × exposure × life. Older growth (life over 0.6-0.95) wilts up to 65% slower |
  | Soil dried | 0.002 × exposure |

- **Exposure** is 1 minus shelter, where shelter is the largest of:
  - marsh or roots, × 1.4
  - soaked soil (moisture from 0.42 to 0.75)
  - water on the ground (4 mm to 3 cm)

  The sea takes nothing.
- **What one pass does** (about 100 simulated seconds under the core, the headless rules check):

  | Ground | Before | After |
  |---|---|---|
  | Bare ash land | ash 0.20 | ash 0.60 |
  | Exposed seedlings | life 0.50 | life 0.33 |
  | An old grove with its own roots | life 0.95 | life 0.91 |
  | Marsh | | untouched |

  At 30% strength the seedlings keep 0.44 of their 0.50.
- **Breaking the front.** Sheltered land under its leading edge costs it up to 0.06 of its strength per second,
  down to 20%. In the test, a marsh 50 m across its path takes it from 1.0 to the 0.2 floor; a single Wetland (about 25 m of full marsh) should leave about half. On open water it keeps its
  strength.
- **The look** (`src/fx/ash_wind_fx.gd`) uses the existing puff shader and GPT-image ash sheets in three layers:
  - rolling grey billows across the whole front
  - fine ash skimming the ground ahead of it
  - a few towering plumes that read on the horizon

  Particle counts scale with the quality preset, from 0.5× to 1.3×. While the front waits on the horizon it
  shows dust only and lays no ash.

## Nahla and the newcomers

- `Tribe.spawn_newcomers(at, people)` puts people outside the village. They stand and sit there, take no part in
  daily life and aren't saved; the mission makes them again on Continue.
- `Tribe.walk_in(path)` walks them over the bridge, then along the village paths to the fire. There they join the
  tribe, and `newcomers_joined` fires.
- **Nahla** (a `woman`) comes with **Noa** (a `girl`) and **Rii** (a `boy`). Their cloth is undyed and sage,
  without the Bloom's greens and ochres.
- A real "Tide-marked" look needs a blue dye in the crowd palette, which belongs to the villagers part.
- Nahla has no portrait yet, so the dialogue box shows her name only.

## Lines and voices

- **Lines:** 45 new lines in `assets/narrative/lines.json`, all with `{emotion}` tags:

  | Speaker | New lines |
  |---|---|
  | The echo | 23 |
  | Elder Oru | 5 |
  | Sela | 8 |
  | Nahla | 5 |
  | UI keys (`mission.wind.*`) | 4 |

  Mission 1 added 3 of the echo's lines; the rest are Mission 2's.
- **The echo:** 23 new clips in the Old Tongue (`voices_echo_tongue.py`), one per line, with a new word: *sauva*,
  wind.
- **Nahla:** a new voice, ElevenLabs "Lily" (velvety, middle-aged), speaking the **Tide tongue**
  (`art/audio/voices_tide.py`). It is the Bloom tongue's sea-going cousin: both come from the Old Tongue, with
  more w- and sh- sounds and long open endings. It uses a Portuguese accent code, where the Bloom and the echo use
  a Finnish one, and has 28 clips across seven emotions.
- **Oru and Sela** speak through their existing Bloom-tongue pools. The villager voices are pooled by emotion and
  length, so their new lines needed no new clips.

## Tests

| Check | Result |
|---|---|
| `mission_logic_test` (new, headless, about 12 s) | **PASS**, 63 checks. With `--world=` on the cached seed-7 world: 65, PASS |
| `compile_check` | PASS |
| `dialogue_test` | PASS (every echo line has its own clip; Nahla's pool covers every emotion) |
| `magic_test --mode=logic` | PASS |
| `menus_test -- --selftest` | PASS |
| Smoke render (`mission_test --wind-shot`, lavapipe, seed 7) | The bridge shows and links. The dust doesn't show (see below) |

`mission_logic_test` covers:
- the wind's shelter rules
- the brush's travel angle
- the front's speed, states and breaking on a marsh
- the Pale Reach, the slope and the marsh band
- the crossing in four cases: an island; a far shore when the island is too far; an island two bridges away; and
  nothing to cross to
- `linked()` before and after a bridge
- the First Rain chaining into Mission 2 after the breather
- Mission 2 played through on a hand-painted world
- a save at the bridge step that continues with the same places, locks and casts, and no second storm
- free play after the last mission

### The smoke render

On seed 7, Mission 2 picked these places: 2 fields, the Pale Reach 100 m out (77% dead, 92% land), the slope 20 m
from the fields, a marsh band 41 m upwind (3 of its 5 points on land), and a far shore 20 m across the water,
123 m from the village.

![The bridge](2026-11-06-missions-1-and-2/bridge_lavapipe.jpg)
*A root bridge grown across the chosen strait. The flood fill finds the walk over it (9 waypoints).*

![The storm](2026-11-06-missions-1-and-2/storm_lavapipe.jpg)
*The storm step: its objective, progress bar and toast, but **no dust front**.*

- **The dust doesn't show** in this capture path, and neither does the campfire smoke. The smoke is an ordinary
  SpellFx effect, so the cause is how this harness renders particles on lavapipe (the world paused, a few
  manual frames), not the wind's effect alone.
- **The dust has to be judged in real time on a real GPU** (`--realtime`).
- **The toast is wrong**: it says "The marsh breaks the wind", but this dev start skipped the marsh step. The front
  broke on the wet, lush fields instead. Fixed after the render: the toast and the reeds line now come only when
  it breaks at the marsh.
- **The storm barely threatened the fields.** The front lost 54% of its strength on the wet, green ground before
  the fields, and they kept 107% of their life. Well-watered fields shelter themselves by design. Whether the
  storm is enough of a threat after a real First Rain is the main tuning question.

## To verify on the GPU machine

From `game/`:

1. **Mission 1 autoplay:** `godot --rendering-driver vulkan res://scenes/dev/mission_test.tscn -- --realtime --shot=build/m1/x`
   - The climb and the green hill should now take real casts.
   - Watch `climb_slope`: it isn't skipped any more.
   - Watch `green_hill`: each quarter of the ring needs a cast.
2. **Mission 2 autoplay:** `... mission_test.tscn -- --mission=2 --realtime --shot=build/m2/x`. It prints:
   - the places it picked
   - the front's position, strength and the fields' kept life every 3 s
   - the bridge
   - the totem and the home
3. **Both in a row:** `... -- --chain --realtime`.
4. **Play it by hand** from a New Journey, and check that:
   - the storm reads as a threat from the village view
   - the dust is visible but not overwhelming
   - the bridge target is easy to find
   - Continue in the middle of Mission 2 resumes sensibly
5. **Perf:** the dust front on High and Ultra (3 emitters, up to about 590 particles on Ultra).

## Known issues and decisions

- **The ash front's look is unverified**: it didn't show in the software render (see above). Check it in real time.
- **The storm hasn't been played on the real world.** Its tuning was checked only with the CPU copy of its rule.
  Whether the fields really dip, and how far the marsh breaks the front on seed 7, has to be watched on a real GPU. The
  autoplay prints the numbers.
- **The wind's path often crosses the sacred hill**, since the Pale Reach prefers the far side of the hill. Young
  growth on the hill can wilt a little: the site stays awake, but its green ring may thin.
- **Nahla's look** borrows the Bloom palette (see above), and she has no portrait yet.
- **The wanderers walk over water** if a path ever fails. If the bridge check passes but the path search fails,
  they walk straight from the far shore to the near one. It shouldn't happen, but it's possible on odd coasts.
- **Continue restarts the current step.** A storm saved halfway blows again from the start, and a half-built
  home keeps its progress.
- **The opening cutscene** (Phase 2) isn't part of this work. The First Rain still begins with its arrival lines.
