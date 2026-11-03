# Camera fix: no more flips from orbit

Fully zoomed out, the camera sometimes flipped the planet. Fixed.

![From orbit](2026-11-03-camera-fix/orbit.jpg)
*From orbit, with Liora's glyph at the centre.*

## What was wrong

The camera measured its heading from a fixed "north" on the planet, rebuilt every frame.
- Near the poles that north spins quickly, so the view spins with it.
- Very close to a pole it switched to a different axis, so the view snapped round, and so did the
  direction a drag moves the globe.
- Holding W toward a pole got stuck there: past the pole "forward" pointed back, so the view bounced on
  the spot.

From orbit one drag crosses a big part of the globe, so this happened often.

## The fix

- The camera now carries its frame along as the view moves (parallel transport). There's no special spot
  anywhere on the planet: you can drag or fly straight over a pole, and the view keeps its orientation.
- Views that are aimed at a compass heading (the title screen, the cinematic tour, the shots in this
  report) still point the same way as before.

| | |
|---|---|
| ![Orbit](2026-11-03-camera-fix/orbit.jpg) | ![The village](2026-11-03-camera-fix/village.jpg) |
| Orbit | The village view, framed as before |

## Tested

A new headless test (`scenes/dev/camera_pole_test.tscn`) drives the camera over the north pole. It
holds W and drags, at orbit (2000 m), 300 m and 40 m, from three starting headings.
- **It passes:** the view never turns more than the ground it travels over, a drag never turns back, and
  W carries on past the pole.
- **The old camera fails it:** on the same path, holding W reached the pole and turned back 2,557 times.

The title, village and orbit views render as before. The compile check passes.
