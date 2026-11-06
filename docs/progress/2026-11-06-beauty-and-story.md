# Milestone 8: beauty, an opening, and a story

Another quality pass on every asset and every character, an introduction cutscene, a story to build missions on, and the first two missions, in one build.

![The village by day](2026-11-06-beauty-and-story/01_village_day.jpg)
*The village by day on Ultra, at 1440p on an RX 9070 XT.*

| | |
|---|---|
| ![The site awake, with the echo](2026-11-06-beauty-and-story/06_sacred_site_echo.jpg) | ![Liora with the bud](2026-11-06-beauty-and-story/10_opening_liora_bud.jpg) |
| The sacred site awake: the echo's face of light over the fallen god | The opening: Liora wakes, and a bud opens in her palm |
| ![The named villagers](2026-11-06-beauty-and-story/04_plaza_named_villagers.jpg) | ![Golden hour](2026-11-06-beauty-and-story/02_village_golden.jpg) |
| Sela, Mimi, Oru and Ilu by the fire | Golden hour |
| ![Night](2026-11-06-beauty-and-story/03_village_night.jpg) | ![Dawn from high up](2026-11-06-beauty-and-story/14_planet_dawn.jpg) |
| Night: the lantern ring on the plaza | The planet from high up at dawn |

## Play it

Download the Windows zip from the release, unzip it and run `AfterTheAsh.exe`. Start a **New Journey** to see the
opening; it plays the First Rain straight after, then Mission 2.

| Action | Control |
|---|---|
| Skip the opening | Hold Esc, Space or a mouse button |
| Walk Liora, glide | Click the land; double-click |
| Spells, totems, Call to Prayer | 1–7; 8, 9; 0 |
| Find Liora | Her portrait at the screen edge, **F**, **Home** |
| Frame timing | **F9** |

## The beauty pass

### Liora
- **Face and eyes:** the eye opening is re-cut, with a natural iris, lashes, a catchlight and softer skin.
- **Hair:** 432 hair locks flow from a centre part into rebuilt plaits, with loose strands framing her face.
- **Clothing:** a slimmer silhouette, a three-fold cowl, a three-wrap sash, flowing folds, and new wool, linen and
  bracer textures.
- **Staff and details:** a twisted staff with carved collars and a cut crystal, a leaf clasp, real toes and
  strapped sandals.
- **Light:** her aura is now a warm gold-white pool of light, no longer lime.
- **Waking clip:** new for the opening. She sleeps leaning on her staff, lifts her head, raises her palm and looks
  up.
- **Animation:** all clips still work. The walk slides 0.4 cm and the run 0 cm.
- **Cost:** she's now about 108k triangles, against 36k, for about 0.1 ms.

![Liora, before and after](2026-11-06-beauty/liora_ba_portrait_day.jpg)

### The villagers
- **Bodies, clothes and hair:** bigger heads and hands, sculpted faces, real pleats, shawls and wraps, beads and
  baskets, and hair as curls, buns, braids and beards.
- **Variety:** up to 10 optional parts per person, two pattern sets per garment, and a new river-teal dye.
- **Named villagers:** **Keeper Ilu, Elder Oru, Mimi and Sela** have their own meshes, faces and clothes, and
  walk in the village as real people.
- **Who survives:** they're the last to fade in a drought, so the story's characters survive.
- **Seen from far away:** distant villagers stand out better, with warm bounce light and a moonlit fill.

![The named villagers, before and after](2026-11-06-beauty/villagers_named.jpg)
*Top: before. Bottom: after: Keeper Ilu, Elder Oru, Mimi and Sela. Their faces come from generated images and
look almost photographic on the stylized bodies. Up close that's a small clash of styles.*

### The fallen god, the echo, and the wildlife
- **The head:** a calm stone face with closed eyes, a glyph circlet and plaited hair, set in a limestone crag. On
  waking, its carved lines and dead roots light up, and vines, ferns and flowers grow over it.
- **The stones:** standing stones with carved pictographs tell the god's story: the gardener, the blooming, the
  fall, the spark.
- **The column of light** is drawn whole by the sky, and the clouds part around it.
- **The echo:** a face of light in the world that turns toward the camera.
- **Wildlife:** on healed land only, never on ash:
  - four kinds of birds
  - butterflies
  - fish with ripples in the shallows
  - dappled deer
  - fireflies at dusk

![The sacred site: dormant and awake](2026-11-06-beauty/sacred_dormant_awake.jpg)

### The world
- **New textures:** thatch, reed, daub, timber, stone, pottery, cloth and wattle on the village.
- **New models:**
  - **The village:** a thatched-roof builder for five buildings, a denser sacred tree, and dressed hut plots.
  - **Rocks and trees:** a new sea stack, sea boulders and fractured rocks; rebuilt willow and blossom trees, and
    new leaves on the oak, blossom and bushes.
  - **Planting:** orchards, oak and birch groves around the village.
- **Light:** billowing clouds that scatter light, a blue hour, a stronger moon and less milky haze at low sun.
  Storms come with slate-grey banks and veils of rain.
- **Winter:** warm dry straw with soft frost, instead of a lush summer meadow.
- **Water:**
  - The beach foam is a painted image instead of a cell pattern, and white water has softer edges.
  - Rain rings are cleaner.
  - The far sea mirrors less of the sunset.
- **Faster at the far village view at night:** indirect light fades with altitude, and the fire's shadow turns off
  above 85 m.

![The village at golden hour, before and after](2026-11-06-beauty/world_ba_village_golden.jpg)

All 62 before-and-after pairs are in [docs/progress/2026-11-06-beauty/](2026-11-06-beauty/).

## The story

`docs/story.md` is a proposal for the whole campaign.
- **Liora** is the fallen god's last spark, hidden as a baby in the Bloom tribe's sacred tree.
- **The ash** is the god's grief. It isn't evil: it's a world that has given up, and it retreats where water runs,
  roots hold and people sing.
- **Five worlds**, one tribe each: **Bloom, Tide, Stone, Ember**, then the Heart.
- **Rival shamans**, each keeping their element alive in a slightly wrong way:
  - Maru Salt-Singer hoards the water.
  - Old Kesh pins the land still.
  - Ash-Eyed Vey burns everything.
- **Two endings.** Liora gives her spark back to revive the god, or, if every world is in harmony, the worlds sing it
  back without her sacrifice.
- **The first world** has five missions. Each has a goal, a lesson, an emotional beat and a memory of the god.

It ends with five open questions.

## The opening

89 seconds after **Begin** on a New Journey (Continue skips it), flowing straight into the First Rain. Hold
Esc, Space or a mouse button to skip; skipping lands in exactly the same state.

| Time | Shot |
|---|---|
| 0–8 s | Black. A warm chime. The echo: "…once, I sang rain onto small worlds." |
| 8–24 s | Past the moon to the grey world |
| 22–48 s | **The fall**, as four painted gold panels: the world held in hands of light, a falling star over the green valley, the same valley greying under falling ash, and an ember asleep in the tree's roots |
| 46–59 s | Down through a real bank of cloud |
| 59–68 s | Over the village to the **dying** sacred tree (it recovers step by step through the First Rain) |
| 68–83 s | Liora wakes (a new clip). A leaf lands in her hand and crumbles to ash, a bud opens in its place. The echo: "…you hear me, little flame?" |
| 83–89 s | The camera rises into the game, the HUD fades in |

- **New audio:** three new echo lines in the Old Tongue and seven ElevenLabs sounds. The levels are measured and
  balanced, and sounds duck under the voice.
- **The panels:** generated with OpenAI image generation in an illuminated-manuscript style.

| | |
|---|---|
| ![A painted panel](2026-11-06-beauty-and-story/08_opening_panel.jpg) | ![The dying tree](2026-11-06-beauty-and-story/15_opening_dying_tree.jpg) |
| A painted panel: the world held in hands of light | The dying tree over the village |

## Mission 1: the First Rain, revised
- **Climbing the hill** counts only where Liora's own casts landed. A spring's brook can't green the hill for her
  any more.
- **The stones wake** only when each quarter of the ring is alive and touched by her casts.
- **At the awakening**, the echo adds: "I hid something once, in a tree… I cannot remember which. Not yet."

## Mission 2: Roots Against the Wind

Right after the First Rain, the Stillness pushes back. An **ash wind** rolls in from the Pale Reach, a dead plain
past the hill: a grey wall of billowing dust under a dark bank in the sky. Where it passes, dry, bare land greys
over and young growth wilts. Only marsh, bound roots and pools break it.

1. **The wind rises**, grey on the horizon.
2. **Bind the slope** with Rootbind (it unlocks here).
3. **A green wall:** a marsh across the wind's path with Wetland (it unlocks here).
4. **Hold through the storm,** 90 seconds of game time. On seed 7, one marsh keeps about 72% of the fields
   alive, and no marsh leaves about a third. It never fails outright: if the fields fall, the storm waits until rain
   and seed bring them back.
5. **Smoke on the far shore:** wanderers. Grow a **root bridge** across the strait.
6. **Nahla**, a Tide woman, and the children Noa and Rii walk over. Nahla has her own voice, in a Tide tongue, and a
   portrait.
7. **Place a Build Here totem;** the village builds them a home.
8. **A night passes;** the mission ends at the fire at dusk.

- **Lines:** 45 new, with Old Tongue voices for the echo and a new one for Nahla.
- **Campaign:** the First Rain chains into Mission 2 after a short breather. Save and Continue remember the mission
  and step.

| | |
|---|---|
| ![The ash front](2026-11-06-beauty-and-story/11_m2_ash_front.jpg) | ![The root bridge](2026-11-06-beauty-and-story/12_m2_root_bridge.jpg) |
| The ash front rolls in over the hill | The root bridge; the wanderers crossing |
| ![Nahla arrives](2026-11-06-beauty-and-story/13_m2_nahla_arrives.jpg) | ![Nahla's welcome](2026-11-06-beauty-and-story/16_m2_nahla_welcome.jpg) |
| Nahla, Noa and Rii | Nahla's first words over the village |

## Tested

- **Played in real time on the GPU** (judged from frames every 1.5–2 s, without sound):
  - the opening, then both missions in a row (about 17 minutes), with no script errors
  - every view on High and Ultra, with no shader errors
- **Headless checks**, all passing on the merged build:
  - compile check
  - the mission logic test (66 checks)
  - the opening test (27)
  - spell logic
  - dialogue
  - the menus self-test
  - the camera over the poles
  - Liora's movement
- **Performance at 1440p on an RX 9070 XT:**

  | View | High | Ultra |
  |---|---|---|
  | Village, day | 160 fps | 118 fps |
  | Village, night | 139 fps | 96 fps |
  | Far village, day | 128 fps | 100 fps |
  | Far village, night | **117 fps** | 83 fps |
  | High up | 188 fps | 155 fps |
  | Orbit | 377 fps | 328 fps |

  Ultra stays above 60 everywhere. High dips to about 108–115 fps only with the storm front on screen.

## Still open

- **Not judged yet:**
  - Pacing, motion, the storm's feel and every sound level need a real playthrough.
  - Nothing here was heard.
- **Liora's waking:** she wakes standing on her staff. Sitting against the roots and rising wasn't made.
- **The opening's close-up** is a little dusky.
- **The spell aim** is a bright lime at night.
- **Nahla's walk-in** takes about 99 s with little to do.
- **Not tested:**
  - the chained run since the last time-lapse change
  - Continue in the middle of Mission 2 in real time
  - the Mac
- **Small things:**
  - The opening's flight leaves the cloud as about one second of flat grey.
  - The test harness crashes on exit (the real game quits cleanly).
  - 90 "not a valid texture" errors at startup, which were already there.
