# The opening: from a dead world to the first moment of play

Part of Milestone 8, following the storyboard in `docs/story.md` ("The opening"). It was built on a machine without a GPU. The timeline, the camera and skipping were checked headless, and six
small software-rendered frames confirmed the framing and the flow into the First Rain. **Nothing has been watched in
real time yet: the look, the pacing and the sound need a pass on a real GPU** (see "To polish on the GPU machine").

## What it is

After **Begin** on a new journey, an 89-second opening plays instead of the plain fly-down, and flows straight into
the First Rain. It doesn't play on Continue. Hold Esc, Space, Enter, a mouse button or a pad button to skip it.

| Time | Shot | What happens |
|---|---|---|
| 0–8.5 s | **Black** | The title fades to black. One warm chime. The echo, subtitled: "…once, I sang rain onto small worlds." |
| 8.5–24 s | **Space** | Black opens on the moon, close (a telephoto lens). The camera pans and widens to the tiny grey world, which settles in the centre. |
| 22.5–48 s | **The memory** | Four painted gold panels, with slow moves and soft dissolves. **1:** the world as it was, green and blue, cradled in two hands of light ("This world was green once."). **2:** a streak of falling light over the green valley and the sacred tree (a deep swell). **3:** the same valley grey under falling ash ("Then the sky broke, and ash fell like snow."), with ash drifting over it. **4:** a tiny ember asleep in the tree's roots. |
| 46–59 s | **Down through the clouds** | From 1300 m above the village, a slow spiral down through the cloud layer. |
| 59–67.5 s | **The village** | Over the plaza toward the shrine and the sacred tree, where the tribe has gathered to pray. Then the camera comes down to Liora on the path below it. |
| 67.5–83 s | **Liora** | Close on her face, eyes shut. She wakes. A leaf of the tree drifts down into her open hand, drains to grey and crumbles into ash. A bud rises from her palm and opens in a green-gold glow. The echo: "…you hear me, little flame?" She looks up as the bud's light lifts away. |
| 83–89 s | **The rise** | The camera rises and turns into the game view, looking past her to the shrine. The letterbox opens, the HUD fades in, and the First Rain begins. |

**The First Rain** no longer repeats what the opening said. Its arrival keeps only arrival.3–5 ("Nothing grows in
the ash…", "But you carry the Bloom…", "Your people have gathered at the shrine… Will you go to them?"). If the
opening was skipped before those lines, or didn't play, the arrival plays in full.

![The black: the echo's first words, and the skip ring](2026-11-06-the-opening/black_5_lavapipe.jpg)
![Space: past the moon to the grey world](2026-11-06-the-opening/space_17_lavapipe.jpg)
![The memory panels](2026-11-06-the-opening/panels.jpg)
![The village: the plaza, the shrine and the sacred tree](2026-11-06-the-opening/village_61_lavapipe.jpg)
![Liora: the bud opens in her palm](2026-11-06-the-opening/close_80b_lavapipe.jpg)
![The handover: the game view, the HUD and the First Rain's first objective](2026-11-06-the-opening/handover_lavapipe.jpg)

*(Software-rendered at 960x540 on a machine without a GPU. Liora's own aura motes smear into streaks in these slow frames.)*

## How it works

- `src/intro/opening.gd` owns the clock. Everything on screen is a function of time: the camera (Main's own
  PlanetCamera, positioned by hand each frame, with its focus and altitude kept in step so clouds, light and sound
  follow), the overlay, the effects, Liora's pose and eyes, and the hour. Lines and sounds fire when the clock
  passes them. So a dev shot can jump to any moment, and a skip lands in the same state as watching.
- `src/intro/opening_overlay.gd` draws the black, the letterbox, the panels (with their moves and dissolves), the
  ash over the grey panels, a gold veil at the memory's edges, and the skip ring.
- `src/intro/opening_fx.gd` makes the leaf (the painted leaf sheet, with a dissolve shader), its ash, and the bud
  (a Blender-scripted seedling whose two leaves unfold).
- **Skipping**: a short dip to black, then the end state, then up into the game view. The end state is Liora at
  her spot, awake and standing; the morning hour (8.4) with the day running; the camera in the game view; the HUD
  up; and the tribe praying 60 seconds more. The lines it had said by then (at least a second of each) are left
  out of the arrival.
- **Liora** wakes on the First Rain's arrival spot, 24 m below the shrine, facing away from it, so the close-up sees
  her face with the sacred tree behind her. She keeps the walk to the shrine, which the mission teaches. She uses
  her existing clips: the channel pose (head bowed, left hand open) while she sleeps and holds the leaf and the
  bud, and idle when she looks up. Her eyes are held shut through the eye shader's `blink`.
- **Dev flags**:
  - `--intro` plays it at once and quits at the end; `--intro=continue` goes on into the First Rain.
  - `--intro-shot=T --shot=PATH` grabs the frame at T seconds. With `--ui` it shows the line spoken then;
    `--intro-ring=P` shows the skip ring.
  - `--no-intro` skips it.
  - `scenes/dev/opening_test.tscn` checks it headless.

## Art, lines and sounds

- **The four panels** came from GPT image. Panel 3 is an edit of panel 2, so the green valley turns grey in place. Raw images
  are in `art/inbox/intro_fall_*`; the game uses JPGs in `assets/ui/opening/`.
- **Three new echo lines** in the Old Tongue (`opening.1–3`). The opening
  also says the existing `arrival.1`.
- **Seven sounds** (ElevenLabs): a chime, the memory's shimmer, the swell of the fall,
  ash like snow, the descent, the leaf crumbling and the bud opening. 
- **No music**: the soundscape's themes stay silent until the hand-over (`Soundscape.music_duck`). Its ambience is
  near silent in the black and hushed under the panels (`ambience_duck`).
- **The bud**: `art/blender/intro_bud.py` writes `assets/models/intro/bud.glb`.
- The skip ring reuses the spell bar's painted slot ring.

## Checks

- `opening_test`: 27 checks pass. They cover:
  - The shots run back to back, and the length is between 75 and 90 s.
  - Lines don't overlap, and each has its voice.
  - The camera never jumps unless black or a panel hides it, never goes underground, and ends exactly in the
    game view.
  - Watching, a held Esc at 9 s, and skip() at 76 s end in the same state.
  - The arrival keeps the right lines.
  - There is no music during the opening, and the soundscape is whole again after it.
- `compile_check`, `dialogue_test`, `menus_test -- --selftest` and `mission_logic_test` (63 checks) still pass.
- A run of the real game at 8x speed (`--intro=continue`) played the whole opening and handed over. The First Rain
  started with arrival.3–5, and then "Walk Liora to the shrine".

## To polish on the GPU machine

- **Pacing and sound**: watch it in real time. Check the line and sound timings (`Opening.LINES`, `SOUNDS`) and
  their levels; the swell and the descent are the loud ones.
- **The moon** is the sky shader's 2° disc, seen through a telephoto lens: it reads as a plain bright ball. A real 3D
  moon, or a little less exposure on it, would make "drifting past the moon" richer.
- **Clouds on the way down**: the camera crosses the cloud layer in under a second. Check that clouds are there to
  pass through (coverage over the village), and maybe slow the descent's middle.
- **Liora's aura motes** float close in front of the lens in the close-up (large soft blobs here). Better: fade them when the camera is within about 2 m.
- **The sacred tree is in full bloom**, but the storyboard says it's dying. A dying look, or a dying variant until
  the First Rain, would help the story .
- **The tribe gathers at the shrine** through a call to prayer from the start. In real time they should be there by
  the village shot (59 s); the dev shots don't show it.
- **The leaf and the bud** sizes and positions: `OpeningFx.LEAF_START` and `LEAF_SIZE`, the palm offset in
  `palm()`, and the bud's `glow`.
- **A "waking" clip** would help. Today she sleeps standing in the channel pose. Better: a
  clip where she sits or kneels against the roots with her head bowed, wakes (breath, lifting her head), and opens
  her left palm upward at chest height (held, so the leaf and the bud sit in it), then looks up and rises to idle.
  Also a "look up" beat, the head tilting up 20–30°.

## Known issues

- Liora wakes on the path below the shrine, not in the tree's roots, so the First Rain still teaches walking. The
  close-up keeps the tree behind her. If she should wake in the roots, the mission's walk step needs a new
  first lesson.
- The echo's face portrait shows with its lines, as in the game. Over the black, a text-only echo line might feel
  purer.
