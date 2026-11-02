# Milestone 5: The First Rain

New after the first playtest: a loading screen, a polished UI, a guide who tells you what to do,
villagers who speak, and a first mission to play. The heroine has a name now: **Liora**.

![The fallen god's echo speaks](2026-11-02-the-first-rain/echo.jpg)
*The fallen god's echo, a face of light with a voice of chimes, guiding Liora on her first walk.*

## Play it

Download the macOS zip from the release, unzip it, right-click "After the Ash.app" and choose **Open**.
If macOS calls it damaged, run `xattr -cr "After the Ash.app"` in Terminal and open it again.
Press **Begin**: the mission starts when the camera lands on Liora.

| Action | Control |
|---|---|
| Walk Liora | Click the land (with no spell chosen) |
| Choose a spell, cast | 1–5 or click a medallion, then click the land |
| Skip or finish a line | Click it, or Space |
| Pause, settings, controls | Esc (a chosen spell is put away first) |
| Turn, zoom, move | Drag, scroll, WASD; Q / E turn |
| Cinematic tour, picture | V, F12 |

## The First Rain

The mission takes about 10 minutes and teaches by doing. The echo and the villagers tell you what
to do, a column of light marks where, and the goals sit top right on a gold vine:

1. **The echo stirs:** "…you hear me, little flame?"
2. **Walk Liora to the shrine**, where the Shrine Keeper tells her the fields are dry and the wells are
   low.
3. **Bring rain to the terraced fields.** Rain unlocks, and its medallion pulses gold.
4. **Plant seeds on the damp ground by the fields.**
5. **Open a spring on the hill below the stones.**
6. **Lead the green up the slope** toward the fallen god's stones.
7. **Wrap the stones in life**, with a progress bar.
8. **The awakening:** the camera frames the site, the god's head wakes, and the echo speaks its first
   words of its own story. Then the mission complete screen.

If you stand still or miss, hints come: "Seeds wither on dry ash. Rain first, then sow where the ground
is dark and wet." Spells unlock as they're taught. Uplift and Volcano wake at the end.

| | |
|---|---|
| ![Walk to the shrine](2026-11-02-the-first-rain/m0_walk.jpg) | ![Rain on the fields](2026-11-02-the-first-rain/m1_rain.jpg) |
| The first step: click the land, follow the light | Rain on the terraced fields, and a rainbow |
| ![The climb](2026-11-02-the-first-rain/m5_climb.jpg) | ![The awakening](2026-11-02-the-first-rain/m6_awakening.jpg) |
| Leading the green up to the stones | The awakening |

![Mission complete](2026-11-02-the-first-rain/m8_complete.jpg)

## Voices

- **The echo** has no words: it speaks in 30 short phrases of crystal chimes, a glassy hum and a distant
  choir, with subtitles. It calls Liora "little flame", and says her name once, at the awakening.
- **The villagers who matter** speak a made-up Bloom tongue, warm and Sims-like, with subtitles:
  - Keeper Ilu, the Shrine Keeper: a grandmotherly storyteller
  - Elder Oru: deep and grumbly
  - Mimi: a bright little girl
  - Sela: a lively gatherer
  - ordinary villagers chatter in speech bubbles

  The tongue has a small vocabulary that comes back (*eyo* hello, *tsu* rain, *nalu* green, *ohmi*
  thanks), and "Liora" is the one real word in it.
- **The script:** 109 lines for the mission, the hints and the village chatter.

![The Shrine Keeper](2026-11-02-the-first-rain/keeper.jpg)

## The UI

- **Loading screen:** a painting of Liora on an ash ridge at dawn, and a gold vine that grows while the
  world is built. It blooms into the logo and fades into the title.
- **HUD:**
  - a day dial with the sky's colour, sun and moon
  - season, people and life
  - goals on a vine with progress rails and a tick-off when done
  - ribbon toasts
  - columns of light on the land, with arrows at the screen edge when they're off screen
  - a ring where Liora walks to
  - cursor states
- **Dialogue:** the echo's golden face in the centre, villagers with painted portraits lower left.
- **Pause menu** (Esc): the world blurs and the sound is muffled. Resume, Settings, Controls, Quit to
  Title, Quit.
- **Settings:**
  - Display: fullscreen, vsync, quality, render scale, clouds
  - Audio: master, music, ambience, effects, voices
  - Game: pace of the days, subtitles, text speed
  - Controls: a painted reference
- **Title:** smoother hover and press feel, a credits line and a version line.

All of it is new GPT-image art (about 50 images) in the title screen's style.

| | |
|---|---|
| ![Loading](2026-11-02-the-first-rain/loading.jpg) | ![Title](2026-11-02-the-first-rain/title.jpg) |
| ![Pause](2026-11-02-the-first-rain/pause.jpg) | ![Settings](2026-11-02-the-first-rain/settings.jpg) |

![The HUD kit](2026-11-02-the-first-rain/hud_kit.jpg)

## Known issues

- **Untested by ear:** nobody has listened to the voices yet. The checks were numeric.
- **Length:** the mission is shorter than the 15 minutes planned: about 10 for a first-time player. The
  climb up the hill goes fast. It's easy to make longer if it feels rushed.
- **Mission screenshots:** a few were taken before the last fixes, so they show every finished goal and
  stacked toasts. In the game, finished goals fold away and toasts fade.
- **Lore, still open:** the echo says it was "a gardener" who "sang rain onto small worlds", and hints
  that it kept one spark close. It's easy to change.
- **Not saved yet:** quitting mid-mission starts it over. Saving comes with the next milestone.

## Next

Milestone 6 is nearly done:
- a living tribe that starts with 25 people, grows, has needs, and can fade away
- a village that grows with huts built in stages
- worship as mana, totems
- casts with build-up and a signature per spell
- performance fixes for the hitches
- a smoother camera
- saving and Continue

It comes as the next release.
