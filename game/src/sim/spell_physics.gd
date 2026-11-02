class_name SpellPhysics
extends RefCounted
## Milestone 7 contract: what each spell does to the world simulation, owned by the dynamics part.
## Caster._apply reads these at the impact and keeps the timing, visuals and sound; SpellDefs keeps the aim
## (radius, reach), cost and look. `amount` is per simulated second over the brush's area, `duration` in
## simulated seconds (0 = use the spell's duration_s). See the plan of milestone 7.

## Rain: a gentle soaking (M7). Until dynamics lands it is M6's WATER brush, a little softer.
const RAIN := {"brush": WorldSim.Brush.WATER, "amount": 0.003}
const SEED := {"brush": WorldSim.Brush.LIFE, "amount": 0.7, "duration": 0.4}
const UPLIFT := {"brush": WorldSim.Brush.UPLIFT, "amount": 0.08}
## The volcano: the cone rises first, then the lava (radius_m of the vent).
const VOLCANO_CONE := {"brush": WorldSim.Brush.CONE, "amount": 0.5, "duration": 5.0}
const VOLCANO_LAVA := {"brush": WorldSim.Brush.LAVA, "amount": 0.3, "radius_m": 7.0}
## New in M7 (dynamics fills the brushes; until then they do nothing).
const WETLAND := {"brush": WorldSim.Brush.WETLAND, "amount": 1.0, "duration": 0.0}
const ROOTBIND := {"brush": WorldSim.Brush.ROOTBIND, "amount": 1.0, "duration": 0.0}
## Rootbind cast on water: the bridge's width and how long it takes to grow.
const BRIDGE := {"width_m": 5.0, "duration": 12.0}
