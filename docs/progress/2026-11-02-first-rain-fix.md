# The First Rain, fixed: walking Liora, and finding her

A fix for two faults in the first build: clicking the land didn't walk Liora, and she was hard to find.

## Play it

Same as before: download the macOS zip from the release, unzip it, right-click "After the Ash.app" and
choose **Open** (if macOS calls it damaged: `xattr -cr "After the Ash.app"` in Terminal). Press **Begin**.

## What was wrong

- **Clicking the land did nothing.** The new loading screen changed the order the game starts up in, and
  the spell system was linked to Liora before she existed. So clicks had nobody to walk, and spells landed
  without her casting them. Now the link is made once both exist, in whatever order they come.
- **Liora was hard to find.** Now:
  - from afar, a warm leaf glyph floats over her head, and her name joins it when you zoom far out
  - when she's off screen, her portrait sits at the screen edge with an arrow pointing toward her
  - click the portrait, or press **Home**, and the camera glides back to her

| | |
|---|---|
| ![From above](2026-11-02-first-rain-fix/far.jpg) | ![Looking elsewhere](2026-11-02-first-rain-fix/away.jpg) |
| From 95 m: the glyph and her name over the plaza | Looking elsewhere on the planet: her portrait at the left edge points the way |

*The glyph and the portrait are drawn a little larger in the build than in these shots.*

## Still coming

Milestone 6 (the living tribe, a growing village, worship as mana, better casts, performance, saving) is
being put together now, and comes as the next release.
