# Milestone 1: a living tiny planet

The first playable build of *After the Ash*. It isn't a game yet, but it shows the world it will live
in: a small round planet buried in the ash of a fallen god, with one green oasis around a spring.
- **Title screen:** the planet turns beneath a rising sun.
- **Begin:** flies you down through the clouds to the oasis.
- **Free camera:** from there you can roam from treetop height up to orbit.
- **Day and night:** a full cycle with a moonlit, starry night.
- **Clouds:** 3D clouds drift across the sky and cast shadows on the land.
- **Sound:** an orchestral soundscape that follows where you are.

The terrain was carved by a real water-and-erosion simulation on the graphics card. That same system
is what will let you reshape the world with rain and lava in Milestone 2.

![Title screen](2026-10-31-a-living-tiny-planet/title.jpg)
*The title screen. The planet is live 3D. The logo, vine menu, ember bud, sun flare, embers and ash
are GPT-image paintings.*

## Play it

Download the macOS build from the release, unzip it, then right-click "After the Ash.app" and choose
**Open** (the build is unsigned). Press **Begin**, and once you've landed:

| Action | Control |
|---|---|
| Turn the world | Drag |
| Descend or zoom out | Scroll, or pinch on a trackpad |
| Move | WASD or arrow keys |
| Turn the camera | Q / E |
| Tilt | R / F, or middle-drag |
| Time faster or slower | ] / [ |
| Pause time | P |
| Clouds on or off | C |
| Cloud detail | F2 (also in Settings) |
| Fullscreen | F11 |
| Save a picture | F12 (to Pictures/After the Ash) |
| Show the controls | H |

The 3D view renders at most around 1440p and is upscaled on Retina screens. If the clouds feel slow,
lower **Cloud detail** in Settings.

## The title screen

![Settings](2026-10-31-a-living-tiny-planet/settings.jpg)
*Settings, on a painted panel: fullscreen, music and ambience volume, cloud detail.*

The title screen was rebuilt from three mockups painted with GPT image. Take B was picked,
the cinematic one: the logo and menu on the left, the planet on the right with the sun rising over
its limb.

![Mockup take B](2026-10-31-a-living-tiny-planet/mockup_take_b.jpg)
*The mockup the title screen is built from.*

- **Camera:** in the real game the camera rides along with the sun, so the planet turns slowly
  beneath a fixed, half-lit light. Dawn-pink clouds trace the line between day and night.
- **Space:** the Milky Way band and nebulae are painted, and wrap around the sky.
- **Painted pieces:** every 2D element is GPT-image art in one style (pale stone, hairline gold,
  ember and leaf accents): the vine, the ember bud, the menu glow, the settings panel, sliders and
  toggles, the hint ribbon, the cursor and the app icon.
- **Sound:** a soft chime on hover, a warm bell on select, and an airy whoosh when you press Begin
  (ElevenLabs).

## The planet

![Orbit](2026-10-31-a-living-tiny-planet/orbit.jpg)
*From orbit: grey ash land, the green oasis, shallow seas, a glowing atmosphere. From up here the
clouds thin to veils so you can see the world.*

![High](2026-10-31-a-living-tiny-planet/high.jpg)
*Lower down. The terrain was carved by erosion, and the dark streaks in the ash are dry riverbeds.*

How the world is made:
- **Generation:** the graphics card builds each world from noise, then runs about 250 steps of rain
  and erosion over it. Water carves valleys, carries sediment down and drops it on the plains.
- **Oasis:** where that water ran, the ground stays damp, and life spreads out from the oasis along
  the old watercourses.
- **Ground:** nine painted materials (ash, rock, grass, soil, sand, riverbed, moss, cracked ash,
  basalt) blend by slope, height, ash, life and moisture.

![Terrain materials](2026-10-31-a-living-tiny-planet/terrain_materials.jpg)
*The ground material set, painted with GPT image and processed into seamless, lit textures.*

## Down on the ground

![The oasis](2026-10-31-a-living-tiny-planet/oasis.jpg)
*The oasis forest: 21 Blender-built models (oaks, beeches, a blossom tree, cypresses, bushes, grass,
flowers, ferns, rocks), scattered from what the soil allows.*

![Golden hour](2026-10-31-a-living-tiny-planet/golden.jpg)
*Late afternoon at ground level, with cloud shadows sliding over the hills.*

![Dusk](2026-10-31-a-living-tiny-planet/dusk.jpg)
*Sunset. On a planet this small you can watch the line between day and night cross the land.*

![Night](2026-10-31-a-living-tiny-planet/night.jpg)
*Night: moonlight, stars, and the last glow on the horizon. Your eyes adapt when you're low over the
night side.*

![Vegetation](2026-10-31-a-living-tiny-planet/veg_overview.jpg)
*The vegetation set in the gallery scene. Life on the left, the stilled ash world on the right: dead
trees and selenite crystals.*

![Crystals at night](2026-10-31-a-living-tiny-planet/veg_crystals_night.jpg)
*Ash crystals glow faintly at night.*

## Sound

- **Music:** two ElevenLabs themes, a sparse *ash* theme and a warmer *bloom* theme, which blend as
  the ground below you comes alive.
- **Ambience:** wind over the ash, an almost silent orbit tone, surf near the coasts, night insects,
  and birdsong at the oasis. The mix follows your altitude, the time of day and what's below you.

The mix levels are educated guesses: the machine it was made on has no sound.

## Known issues

- **Distant forests:** no simplified far version of the trees yet, so beyond about 650 m they fade out
  instead of thinning gradually.
- **Blossom tree:** up close its clumps look a bit like pom-poms.
- **Clouds:** they look a little different at each altitude. Their density fades as you climb, so
  they're full cumulus from below and veils from orbit.
- **Untested on Metal:** so far it has only been rendered on a software GPU.

## Next: Milestone 2, rain carves a river

Cast rain on a dead hillside and watch the water run, cut a channel and wash the ash away, with
green following the water. Wake a volcano and its lava cools into new land. The erosion simulation
that shaped this world already runs on the GPU; next it runs live, under your hand.
