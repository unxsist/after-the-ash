# After the Ash

![The village on its small planet, by day](docs/progress/2026-11-06-beauty-and-story/01_village_day.jpg)

A god game about bringing a dead world back to life. You play Liora, a shaman who walks small, round planets buried in the ash
of a fallen god. You set nature in motion, your tribe follows the life you create, and the estranged elemental tribes come
home one by one.

It is a personal project and a work in progress, inspired by *Populous: The Beginning*, with a different heart: you do not
conquer a world, you heal it. The first two missions can be played.

## What it tries to be

- **A world that is a simulation.** Rain carves rivers, lava cools into new land, forests spread over wet soil. Spells start
  processes; they do not place results.
- **A living tribe.** Little people who build, farm, worship and move by themselves. You nudge them.
- **A small planet you can see whole**, from a shoulder on the ground out to orbit without a cut.
- **Wonder first.** There is conflict, but no gore, and the blight is grief rather than a monster.

The whole idea is in [docs/VISION.md](docs/VISION.md), the story proposal in [docs/story.md](docs/story.md).

## How it grew

Everything here was made between 31 October and 8 November 2026. Each step has a report with many pictures in
[docs/progress/](docs/progress/README.md).

| | |
|---|---|
| ![The planet from orbit](docs/progress/2026-10-31-a-living-tiny-planet/orbit.jpg) | **31 October: a living tiny planet.** Only a world to look at: sea, sky and clouds from the ground to orbit, and one oasis. |
| ![A volcano](docs/progress/2026-10-31-rain-carves-a-river/volcano.jpg) | **31 October: rain carves a river.** Five spells through a live simulation of water, erosion, lava and plants. |
| ![The village at dusk](docs/progress/2026-11-01-the-tribe/village_dusk.jpg) | **1 November: the tribe.** A heroine, a village, 140 people living their day, and a sacred site that can wake. |
| ![The sacred site wakes](docs/progress/2026-11-02-the-first-rain/m6_awakening.jpg) | **2 November: the first mission.** The First Rain, with the voice of the fallen god, a loading screen, a new interface and settings. |
| ![A grown village](docs/progress/2026-11-02-the-tribe-lives/village_grown.jpg) | **2 November: the tribe lives.** Named villagers with needs, births and losses, a village that grows where the land heals, saving. |
| ![The village on its hill](docs/progress/2026-11-03-the-land-answers/village_hill.jpg) | **3 November: the land answers.** Rain soaks instead of floods, spells have a reach, marsh and roots join them, and water, erosion and life respond. |
| ![A bridge of roots](docs/progress/2026-11-06-beauty-and-story/12_m2_root_bridge.jpg) | **5 and 6 November: a real graphics card, an opening and a second mission.** The first run on a gaming PC, an opening of 89 seconds, and Roots Against the Wind. |
| ![Liora: the concept and the model](docs/progress/2026-11-07-liora/concept_vs_game.jpg) | **7 and 8 November: everything again, better.** New people and a new Liora, then every building, rock, tree and animal rebuilt with a better way of working in Blender. |

## What works and what does not

Works: the simulation, eight spells, the village and its people, two missions with the opening, saving and continuing, quality
settings from Low to Ultra. On an RX 9070 XT at 2560x1440 it runs at 110 to 330 frames a second on High.

Not yet: the other three missions of the first act, the four other worlds, the other three tribes. The last report
[says plainly](docs/progress/2026-11-08-premium-rollout.md) what is still weak: most of the assets are good, none is as good as
hoped. How it runs on a Mac and on low settings was not measured after the last changes.

## Running it

Finished builds for Windows, Linux and macOS are under Releases. They are not signed, so Windows and macOS warn at the first start.

From the source: open `game/project.godot` with **Godot 4.7** (Forward+). The first import takes a while. A graphics card with
Vulkan or Metal is needed for the simulation.

The models come from scripts in `art/blender/`; the finished ones are in `game/assets/models/`.

## Credits

Made by unxsist with Claude (Anthropic). Textures, icons and paintings with GPT image; people from Meshy, fitted onto the
game's own skeletons in Blender; everything else modelled by scripts in Blender. Fonts: Cinzel and Cormorant (SIL Open Font
License, texts beside the fonts).

The sounds, voices and music came from ElevenLabs. Its terms do not allow the loose files to be passed on, so they are not in this
repository. A build from this source is silent.

No licence has been chosen yet: all rights reserved.

*The history was tidied before publishing: times, generated audio and working notes were left out.*
