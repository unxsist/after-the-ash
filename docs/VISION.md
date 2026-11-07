# After the Ash — Vision

*Working title. Decisions of 2026-10-31.*

A god game heavily inspired by **Populous: The Beginning**, rebuilt around a different heart: you don't conquer a world, you **bring a dead one back to life**. You play a shaman who walks small, round planets covered in the ash of a fallen god. You set the forces of nature in motion, your little tribe follows the life you create, and the estranged elemental tribes come home one by one.

A personal project without shipping pressure: it should be very beautiful and a joy to play.

---

## Pillars

What we protect at all costs, in order:

1. **Breathtaking visuals.** Lush and semi-realistic. Fewer systems that look stunning beat many systems that look fine.
2. **Nature does the work.** The world is a simulation. Rain carves rivers, lava cools into new land, forests spread across wet soil. Your spells start processes. They don't place results.
3. **A living tribe.** Little people building, farming, worshipping and migrating on their own. You watch them and nudge them.

Also wanted, but may be simplified if it fights the pillars: a seamless zoom from ground to orbit, and the full weather/season cycle.

## The fantasy

All four things that made the original magical stay: **casting big spells, reshaping the land, tiny living people, and the round planet.** What changes is the *why*. The mood is **wonder and serenity**: conflict exists, but beauty comes first. Destruction is **dramatic but bloodless**. People get flung, swept away or vanish in smoke, with no gore.

Influences: **Terra Nil** (restoring dead land), **Black & White** (followers who respond to you), **Journey / Ori** (overwhelming beauty, music, emotion without words), and of course **Populous: The Beginning**.

## Core decisions

| Topic | Decision |
|---|---|
| Mode | Single-player campaign |
| Platform | PC desktop; first tested on a **Mac with an M-series chip** |
| Engine | Godot 4.7, Forward+ renderer (Metal on Mac) |
| You are | **Liora** ("my light"), a Bloom shaman: a single avatar on the ground, a fixed heroine with a face and story. She can fall and reincarnate. The fallen god's echo calls her "little flame". |
| Control | **Indirect influence.** Followers live on their own; you nudge them with totems, blessings and signs. |
| Pace | **Slow and contemplative.** Long stretches of shaping and nurturing, with climactic moments in between. |
| Victory | **World harmony**: the world is restored, the elements are in balance, the sacred sites are awake, the ecosystem lives |
| Failure | **Real stakes.** Your tribe can die out or the blight can win, and then you restart the world. |
| Worlds | A **handful of handcrafted worlds** (~4–5) that **grow in size** across the campaign |
| Camera | **Seamless ground to orbit**, from the heroine's shoulder out to the whole globe in space |
| Story | **Echoes in sacred sites.** Awakened sites reveal fragments of the fallen god's story. No narrator. |
| Music | **Ethereal orchestral**: strings, choir, solo instruments that swell with discovery |
| UI | **Elegant and painted**: a hand-crafted UI, like an illuminated manuscript or carved stone |

## The world

**The blight is ash and stillness.** It is the grey, silent, crystalline remains of a fallen god. It's eerie and beautiful, but it's death: nothing grows, water doesn't run, the people can't live on it. It **spreads** and has to be pushed back.

**The four elements**, one per estranged tribe: **Tide · Stone · Ember · Bloom.**

**Living-world systems.** All four are in:
- **Day/night**, with the sun crossing the globe, firelit villages at night and the terminator line visible from orbit
- **Weather**: rain, storms, fog and snow that move across the planet and feed the simulation
- **Seasons**: blooming springs, harvests, harsh winters that affect the people and the blight
- **Dynamic water**: oceans, rivers that carve land, tides and floods. Water is the engine of erosion.

**Terraforming is natural, not direct.** There's no sculpting brush and no "flatten" button. You call rain and it erodes a valley; you wake a volcano and its lava builds a peninsula; you seed roots and they bind the soil. The land reshapes itself over time.

## Your power

**Mana comes from three sources**, and they feed different kinds of magic:
- **Worship**: followers praying at shrines and dancing around fires
- **The living world**: the greener and more balanced the planet, the stronger you are
- **Elemental wellsprings**: springs, vents and ancient groves you claim and tend

**Casting is a readable spell bar with element combos.** You pick a spell and click a target, and combining elements unlocks new effects. A first sketch:

| | Tide | Stone | Ember | Bloom |
|---|---|---|---|---|
| **Tide** | Rain | Spring (a river source) | Steam (clouds that drift and rain elsewhere) | Wetland |
| **Stone** | | Uplift | Volcano (lava that builds land) | Rootbind (soil that holds, land bridges of roots) |
| **Ember** | | | Spark | Renewal burn (clears ash into fertile soil) |
| **Bloom** | | | | Seed |

## The people

- **A crowd with a notable few.** Mostly a charming crowd that reads as a tribe, plus a few named elders, heroes or prophets who matter.
- **Classic scale: ~200 at peak.**
- On their own they **build and expand** (choosing where to settle and growing villages organically), **gather and farm** (fields appear on healed land), **worship** (visible devotion that powers you) and **explore and migrate** toward newly healed land, spreading life as they go.

## Uniting the tribes

Your goal is to **unite all four elemental tribes**. You win one over by:
- **Healing their land**: cleansing the blight around them, restoring their sacred element
- **Awe and miracles**: wonders performed near them, so their followers drift over one by one
- **Fulfilling their prophecy**: a quest-like condition tied to their culture and element

Rival tribes also push back. Their shamans have their own vision of the world and reshape it their way until you win them over.

**When a tribe unites with you, its shaman merges into the heroine.** She absorbs their element, which brings a visible transformation and new powers. By the final world she is a being of all four.

## Art direction

- **The world**: lush and semi-realistic. Rich materials, real water, atmospheric scattering, volumetric clouds, dramatic light.
- **People**: 3D, scripted in Blender. Simple stylized villagers with strong silhouettes in tribal garb, readable from above. The **heroine is a more detailed, expressive model** with effects.
- **3D assets**: procedural or scripted in Blender, exported as glTF. **Characters** (since 2026-11-07) come from Meshy image-to-3D, from GPT-image concept sheets, fitted onto the game's skeletons in Blender.
- **2D assets** (UI, icons, concept art, textures, skies): GPT image.
- **Audio**: ElevenLabs (SFX and music).

## Proposed campaign shape (to discuss)

One estranged tribe per world, worlds growing larger:

1. **The first ember**: a tiny ash rock. The heroine and a handful of Bloom followers, a first rain, a first green valley. Teaches the core loop.
2. **Tide world**: archipelagos and dry seabeds. Bring the oceans back.
3. **Stone world**: shattered highlands. Uplift, quakes, holding soil together.
4. **Ember world**: cold volcanic fields. Waking fire without burning everything.
5. **The fallen god**: the largest world, where balance between all four elements is everything and the last echoes tell how the god fell.

## Technical direction (sketch)

- **Planet**: a cube-sphere (6 faces) with simulation layers as textures (rock, soil/sediment, water, lava, ash, vegetation, moisture, temperature). Terrain is displaced on the GPU from those layers, so sim updates show up immediately. A chunked quadtree LOD per face makes the ground-to-orbit zoom possible.
- **Simulation**: GPU compute shaders (`RenderingDevice`). A shallow-water "virtual pipes" model for water and hydraulic erosion, the same model with viscosity and cooling for lava, and cellular spread for vegetation, ash and moisture.
- **Atmosphere**: physically based scattering that works from both ground and orbit, a raymarched cloud shell, and weather as advected fields that feed rain into the sim.
- **People**: a needs/utility AI with a shared job board, and flow-field pathing on the cube-sphere grid. Instanced animated meshes.
- **Vegetation**: Blender-built trees, grass and rocks, GPU-instanced (MultiMesh), with density driven by the sim layers.

## Milestones

1. **A living tiny planet.** Visuals only, pure awe. A small globe you can zoom from the surface out to orbit. Oceans, atmosphere, clouds, day/night, stars, ash and first green patches, a few Blender trees and rocks.
2. **Rain carves a river.** The simulation core. Cast rain on a dead hillside: water flows, erodes and washes ash away, and green follows the water. Volcano → lava → new land.
3. **The tribe.** The heroine and villagers built in Blender. Autonomous life (settle, gather, farm, worship, migrate), the three mana sources, the spell bar with combos, the first painted UI.
4. **The first world.** A spreading blight, a sacred site that awakens with an echo, the first estranged tribe and its union with the heroine. ElevenLabs audio and music. Playable start to finish.
5. **The campaign.** The remaining worlds, seasons and weather in depth, the full spell set, polish.

## Open questions

- The heroine (Liora, named 2026-11-01): what she is to the fallen god
- Which element she starts with (proposal: Bloom, since it fits "restoring life")
- The cultures of the four tribes: names, architecture, clothing, rituals
- What a sacred site looks like and what wakes it, per element
- How rival shamans act against you before they're won over
- Saving: anytime, or tied to milestones within a world
- More title ideas besides *After the Ash*
