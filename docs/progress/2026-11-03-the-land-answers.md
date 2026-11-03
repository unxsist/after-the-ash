# Milestone 7: the land answers

Rain is a gentle soaking now, not a flood. Every spell has a reach:
click beyond it and Liora runs into range and casts. She walks twice as fast, runs on long trips, and
glides as a streak of light on a double-click. The land answers spells in readable ways, there are two new
spells (Wetland and Rootbind), the trees and plants are rebuilt, and the graphics target is a gaming PC
now. The echo has a voice.

![The village on High](2026-11-03-the-land-answers/village_high.jpg)
*The village on High, mid-morning, with everything in: the calm meadow on the hills, the new
trees, the new ground, and the seven spells and three totems on the bar.*

| | |
|---|---|
| ![Dusk on Ultra](2026-11-03-the-land-answers/dusk_ultra.jpg) | ![The village hill](2026-11-03-the-land-answers/village_hill.jpg) |
| Dusk on Ultra, with Liora's glyph by the shrine | The village hill from low over the ash |

![The plaza](2026-11-03-the-land-answers/plaza_high.jpg)
*The plaza on High: the people begin a new home.*

## Play it

**Windows is the main build now.** Unzip `AfterTheAsh-windows-x86_64.zip` from the release and run `AfterTheAsh.exe`.
SmartScreen may warn about an unknown publisher: choose **More info** and then **Run anyway**. It starts on
the **High** preset; try **Ultra** in Settings → Display on a strong card.

The Mac build is still there, on **Medium** by default: unzip, right-click "After the Ash.app" and choose
**Open** (if macOS calls it damaged: `xattr -cr "After the Ash.app"` in Terminal).

| Action | Control |
|---|---|
| Walk Liora | Click the land (she runs on long trips) |
| Spirit glide | **Double-click** the land |
| Choose a spell, cast | **1–7**, then click the land; out of reach she walks there first |
| Totems, Call to Prayer | **8, 9**, and **0** |
| Stop her, cancel a cast | Right-click or Esc |
| Find Liora | Click her portrait at the screen edge; **F** follows her, **Home** jumps to her |
| Move, turn and tilt | Drag to move, right-drag to turn and tilt, scroll to descend |
| Frame timing | **F9** |

## Spells and targeting

- **Reach:**
  - Every spell has a reach, measured along the ground from Liora: Seed and the totems 25 m, Wetland
    35 m, Rain, Spring and Rootbind 40 m, Uplift and Volcano 60 m.
  - Click beyond it and Liora hurries to a spot just inside her reach, faces the target, and casts.
  - The mana is checked when you click and spent when she casts.
  - A new click, a right-click or Esc stops her.
- **The aim** shows exactly the spell's area on the ground in its element's colour. It follows the slope
  and pulses gently, and it paints only the ground: trees, people and houses inside the area stay clean.
  When the target is out of reach, a faint dotted path shows where she'll go.
- **Rain** is a gentle soaking: 20 m across, 15 seconds. The storm is smaller, with softer rain and
  sound and no thunder.
- **Two new spells:**
  - **Wetland** (Tide + Bloom): marsh, reeds and shallow pools that hold water and grow life fast.
  - **Rootbind** (Stone + Bloom): roots bind the soil against erosion. Cast it on water and a root bridge
    grows from the shore near Liora toward the target.

  Both have new medallions, effects and sounds.
- **Mana, retuned:**

  | Key | Spell | Reach | Cost (was) |
  |---|---|---|---|
  | 1 | Rain | 40 m | 12 (25) |
  | 2 | Spring | 40 m | 50 (60) |
  | 3 | Wetland | 35 m | 30 |
  | 4 | Seed | 25 m | 10 (15) |
  | 5 | Rootbind | 40 m | 28 |
  | 6 | Uplift | 60 m | 60 (35) |
  | 7 | Volcano | 60 m | 90 (80) |

  Worship and the living world bring in about 1 mana a second. Rain and Seed cost about ten seconds of
  that, Uplift about a minute, and the Volcano most of a full orb.

| | |
|---|---|
| ![The aim on the village](2026-11-03-the-land-answers/spells_aim_village.jpg) | ![Out of reach](2026-11-03-the-land-answers/spells_aim.jpg) |
| Wetland's area on the village: houses, trees and Liora stay clean | Out of reach: a faint path to where she'll stand |
| ![Wetland](2026-11-03-the-land-answers/spells_wetland.jpg) | ![Rootbind](2026-11-03-the-land-answers/spells_rootbind.jpg) |
| Liora casts Wetland | Rootbind: golden roots spread through the ground |

## Liora moves

| | Walk | Run |
|---|---|---|
| Speed | 1.5 m/s (was 0.73) | 4.2 m/s |
| When | short trips | trips over 12 m, or when she goes to cast |

- **New walk and run animations**, baked in Blender, with no foot sliding. When she runs, the mantle and
  braids stream back, and she carries the staff like a spear.
- A 30 m trip takes 8 seconds now (it took 41).
- **Spirit glide:**
  - On a double-click she comes apart from the feet up along glowing gold seams, flies low over the land
    as a streak of light at about 30 m/s, and re-forms in a burst of light and leaves.
  - It costs 6 mana and has a 4-second cooldown.
  - The camera follows her if it was near.
- Walks and glides **stop at the shore** instead of wading into the sea.

| | |
|---|---|
| ![The glide](2026-11-03-the-land-answers/liora_glide.jpg) | ![The run](2026-11-03-the-land-answers/liora_run.jpg) |
| The glide, from the oasis out over the ash | The run |
| ![Dissolving](2026-11-03-the-land-answers/liora_dissolve.jpg) | ![Re-forming](2026-11-03-the-land-answers/liora_reform.jpg) |
| She comes apart into light | …and re-forms |

## The echo's voice

- **The voice:** the echo speaks now. It's a calm, mystical woman's voice (ElevenLabs "Alma") speaking
  the **Old Tongue**, an invented language that is the ancestor of the villagers' Bloom tongue. It has
  long open vowels and soft consonants, and a few words come back:
  - *naeli*: little flame
  - *aora*: light
  - *isua*: water
  - *nalua*: green
  - *shaela*: ash
- **Not too much:** story lines say about half as much as their subtitle, and long hints get a short
  phrase under the full text.
- **The mix:** a faint shimmer of the old chimes and a small stone-hall reverb sit under the voice, at the
  same loudness as the villagers. All 49 echo lines are voiced.

| Subtitle | Spoken |
|---|---|
| …you hear me, little flame? | …Aaa… naeli? Eo olae ema? |
| This world was green once… | Veia nalua, auru… ela sae liruu. Shaela, shaela. |
| …I am sorry, little flame. | Shaela ema… surae, naeli. |
| Liora. Your people named you… | Liora… aora-ema. Vaa, vaa. |

## The land answers

- **Rain soaks in:**
  - One cast is about 2.4 cm of rain. The soil drinks most of it (it darkens and stays damp for
    minutes), a thin film runs into the hollows as puddles, and some of the ash washes off.
  - Three casts in a row make a small stream. Nothing floods by accident any more.
  - The weather's showers and the shrine's awakening soak the same way.
- **Water behaves:**
  - Water soaks into the soil, drains into the ground water and evaporates in the sun, and the wells
    follow the ground water.
  - Streams run, and water races down steep slopes.
  - A spring is a brook that reaches a lake in about 2 minutes, instead of drowning the valley.
- **The land reshapes visibly:**
  - Erosion is gentle now. A brook cuts a gully about a metre deep over a few minutes, pools fill with
    silt, and stream banks slump.
  - Roots hold banks up to about 65°.
- **Spells combine:**
  - Water on lava makes steam and black rock, and fire spreads from lava into dry growth.
  - Seeds on damp soil grow into a grove; on dry ash they wither.
  - A living front creeps out from wet, green ground.
  - Ash drifts back onto dead land, so rain alone doesn't green the ash.
- **Wetland** makes marsh with pools fed by the ground water. Reeds and willows come up on it.
- **Rootbind:**
  - Rooted soil erodes about 85% less.
  - The root bridge grows across water from the shore, up to about 40 m long.

| | |
|---|---|
| ![Soaked ground](2026-11-03-the-land-answers/dynamics_soak.jpg) | ![A marsh](2026-11-03-the-land-answers/dynamics_marsh.jpg) |
| Two rains on a dry slope: darker soaked ground, pools in the hollows | Wetland on a shore: moss, peat and pools |
| ![A spring's brook](2026-11-03-the-land-answers/dynamics_spring_run.jpg) | ![Lava meets the sea](2026-11-03-the-land-answers/dynamics_lava_shore.jpg) |
| A spring up a hillside after 150 s: its brook runs white down the ridge | Lava pours into a cove and crusts over where it meets the water |

## Nature, rebuilt

- **The trees:**
  - All nine trees (oak, giant oak, beech, birch, willow, olive, blossom, cypress, thuja), the bushes and
    the broom are rebuilt in Blender.
  - Their crowns are clean painted leaf sprays, all new GPT-image art.
  - Each has a far version made of a few big leaf masses, so distant crowns don't fizz.
- **No more blur or shimmer:**
  - Leaves keep their edges at every distance.
  - Their flutter fades with distance, so it doesn't crawl under the anti-aliasing.
  - Light shines through the leaves.
- **Order instead of chaos:**
  - **Groves:** groves of one or two kinds, with clearings and meadows between them, and birches and
    bushes on the edges.
  - **Under the trees:** ferns and moss grow beneath, and giant oaks stand at the heart of big groves.
  - **Where things grow:** willows and reeds by water and on marsh, cypress and olive on dry slopes, scree
    and broken rock on steep ground.
- **The village meadow:** the pale, fuzzy blobs on the village hills were straw-coloured grass plumes, and
  they're gone. The hills are a calm meadow now.
- **Real grass** grows around the camera when you're low, with wind (on Medium and up).

![Before and after, from the village camera](2026-11-03-the-land-answers/nature_village_before_after.jpg)
*M6 on the left, M7 on the right. The bottom row is at 1:1: speckled straw tufts against a calm meadow.*

| | |
|---|---|
| ![A grove](2026-11-03-the-land-answers/nature_grove.jpg) | ![Into the canopy](2026-11-03-the-land-answers/nature_canopy_close.jpg) |
| The wild oasis grove | Down into the canopy: willow, thuja, beech |

![The new trees](2026-11-03-the-land-answers/nature_trees.jpg)

## Graphics for a gaming PC

- **Sharp:**
  - The 3D view renders at full resolution on PC. M6 auto-scaled to about 74% and stretched it back up,
    which was the blur.
  - High and Ultra use FSR 2 at 100% purely as anti-aliasing, with light sharpening.
- **Light:**
  - Sun shadows cover where you're looking, and the moon casts soft shadows at night.
  - Ambient occlusion actually works now (in M6 it did almost nothing).
  - Screen-space indirect light (SSIL) and contact shadows run on High and Ultra.
- **Sky:**
  - Mist gathers in the valleys at dawn, with light shafts through the trees.
  - Clouds render at half resolution, which pays for richer clouds on High and Ultra.
  - The night has a soft moonlit glow.
- **Smoother:** the mist's shaders compile behind the loading screen, the sun's shadow pass no longer runs
  all night, and the simulation's work per frame follows the preset.

| | Low | Medium | High | Ultra |
|---|---|---|---|---|
| Anti-aliasing | SMAA | TAA | FSR 2 at 100% | FSR 2 at 100% |
| Shadows | 2048, 2 cascades | 4096 | 4096, soft sun, moon | 8192, soft sun, moon |
| Ambient occlusion, indirect light | – | AO low | AO medium, SSIL low | AO high, SSIL medium |
| Valley mist | – | yes | yes, filtered | finer, filtered |
| Clouds (steps) | 40 | 64 | 96 | 144 |
| Grass field | – | sparse | full | dense |
| Default on | | macOS | Windows, Linux | |

| | |
|---|---|
| ![Dawn on High](2026-11-03-the-land-answers/light_dawn_high.jpg) | ![Dusk on Ultra](2026-11-03-the-land-answers/light_dusk_ultra.jpg) |
| Dawn at the village on High, mist on the low slopes (before the nature pass) | Dusk on Ultra |
| ![Night](2026-11-03-the-land-answers/light_night_high.jpg) | ![From high up](2026-11-03-the-land-answers/light_high_clouds.jpg) |
| Night: a dim blue moon, lanterns and the fire | From high up: half-resolution clouds without edge artefacts |

## Ground and water

- **Sharper, cheaper ground:**
  - M6 blended up to 9 textures per pixel. Now each pixel keeps its strongest 2 (Low), 3 (Medium and High)
    or 4 (Ultra), with soft edges, so nothing pops.
  - That cuts a typical terrain pixel from about 37 texture reads to 21–25 on High.
  - Detail up close on High and Ultra, and slow colour drift far away to hide the tiling.
- **Cliffs** get rock projected from the side, with strata that stay level, so steep slopes don't stretch.
- **Ash** glitters with single crystal grains up close.
- **New textures:** soil (a rich loam) and meadow (turf in flower), plus five from the earlier session
  (ash, grass, moss, mud, basalt), all GPT image.
- **Wet ground:** soaked ground darkens and turns glossy, puddles in the hollows mirror the sky, and drops
  ring the puddles while it rains. Old riverbeds only show in real channels, so a soaked field reads as a
  soaked field.
- **Water:**
  - Rivers and lakes get depth colour, refraction and sky reflections, plus screen-space reflections on
    High and Ultra, and caustics drifting on their beds.
  - Foam only where water really flows.
  - **Waterfalls** streak down steep slopes and land in a white plunge.
  - Rain rings on rivers, puddles and the sea.
- **Root bridges** read as land: bark sides and leaf litter, with no beach foam washing over them.

| | |
|---|---|
| ![A spring's waterfall](2026-11-03-the-land-answers/ground_spring_run.jpg) | ![Soaked, close up](2026-11-03-the-land-answers/ground_rain_soaked.jpg) |
| Turf and soil on the ridge, the sea's shoals and surf, and a spring pouring down the cliff | Close up in the rain: soaked dark ground, and the new grass |
| ![Pools after rain](2026-11-03-the-land-answers/ground_soak_pools.jpg) | ![The bridge deck](2026-11-03-the-land-answers/ground_bridge_deck.jpg) |
| After two rains, runoff stands in clear pools in the channel; the ash beside it stays ash | A root bridge's tip: bark and roots, free of foam |

## Tested

Everything below ran on the merged build:

- **The First Rain autoplay** on the full planet: **MISSION COMPLETE**, with no errors during play. Ten casts
  needed a walk into range first, and all of them landed (in the spells run).
- **Headless checks:** compile check, spell logic (81 checks: reach, orders and every way they end, mana
  timing, stand points around rivers and at sea, bridges, glide routing), Liora's movement (speeds,
  stopping on the spot, glide timing and cooldown, the shore), dialogue (every echo line has its clip),
  and the menus self-test. All pass.
- **Shaders:** terrain, water and ocean compile at every preset.
- **The simulation lab:** every target passes except ash drift (rain soak, three rains, spring, Wetland,
  Rootbind, bridge, lava into the sea, seeds, the living front, fire, and no stray water without a
  spell).
- **Windows:** a test export built a working `.exe` with Vulkan, the D3D12 fallback and the shader caches
  inside. It hasn't been run on Windows yet.

## Known issues

- **Frame rates are unmeasured.** This machine renders in software (about 30 seconds a frame), so "1440p60
  on High" is the budget the presets are built to, not a measurement. **F9** shows the real numbers.
- **Nobody has heard the echo's voice yet:** every choice was measured, not listened to. She also says
  "Liora" a little like "Lioda" (the voice taps the r; four retakes did the same). The subtitle is right.
- **The First Rain got shorter:** about 5 minutes of mission time for the autoplay, against 13 before. Liora
  runs now, and the spring's brook greens the slope by itself, so the "climb the slope" step finishes on
  its own. The hill could ask for more.
- **The root bridge is short in the tests:** the demo stopped it at the first deep water. In play it grows
  up to 40 m toward where you aim, but nobody has seen a long one yet.
- **Effects:**
  - Steam plumes over lava meeting water are reported by the simulation, but never showed in a render.
  - Waterfalls are modest from the village camera (no spray yet).
  - Rain rings are hard to see from high up.
- **Nature:**
  - The willow has a few bare twig stubs on top.
  - Grass can hide a brook below a waterfall.
  - The grass field pops once when the camera crosses a cube-face seam.
  - Few trees stand around the village at the start: the groves would grow where the village sits, and
    the land around fills in as life spreads.
- **Lighting:** the valley mist fades at the day–night line instead of ending in the planet's shadow.
  Contact shadows can leave faint dark edges on thin things seen edge-on.
- **Not judged in motion:** shimmer and the anti-aliasing were only checked in stills here.

