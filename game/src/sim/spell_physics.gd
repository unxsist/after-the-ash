class_name SpellPhysics
extends RefCounted
## Milestone 7 contract: what each spell does to the world simulation, owned by the dynamics part.
## Caster._apply reads these at the impact and keeps the timing, visuals and sound; SpellDefs keeps the aim
## (radius, reach), cost and look. See the plan of milestone 7.
##
## Units: `amount` is per simulated second (the brush applies amount x STEP_DT every step; one nominal game
## second is 60 steps = 7.2 simulated seconds). `duration` is in nominal game seconds (0 = use the spell's
## duration_s). The numeric targets these were tuned against are checked by src/sim/sim_lab.gd.

## Rain: a gentle soaking. Meters of rain per simulated second at the centre (even over the inner half of
## the area, thinning to the edge). Over a 15 s cast that is about 2.4 cm: the soil drinks most of it (soil
## moisture from about 0.25 to 0.7), only a thin film runs off into the hollows (puddles of about 10 cm at
## most, none beyond 1.5x the radius), and about a fifth of the ash washes off. Three casts in a row saturate
## the soil and the runoff gathers into a small stream.
const RAIN := {"brush": WorldSim.Brush.RAIN, "amount": 0.00022}
## Seed: life jumps to `amount` under the brush (and the soil gets a little damp, BRUSH_PARAMS). On wet ground
## it grows into a grove and spreads; on dry ash it withers within a couple of minutes.
const SEED := {"brush": WorldSim.Brush.LIFE, "amount": 0.7, "duration": 0.4}
## A spring: water welling up for good (duration -1). M7: about 0.8 m^3 per simulated second, a brook that
## finds the sea or fills a lake within a couple of minutes rather than flooding the valley (M6 used 0.22 over
## 5 m: about 12x more). WorldSim.add_effect gives every permanent water source these values.
const SPRING := {"brush": WorldSim.Brush.WATER, "amount": 0.05, "radius_m": 3.0, "duration": -1.0}
const UPLIFT := {"brush": WorldSim.Brush.UPLIFT, "amount": 0.08}
## The volcano: the cone rises first, then the lava (radius_m of the vent).
const VOLCANO_CONE := {"brush": WorldSim.Brush.CONE, "amount": 0.5, "duration": 5.0}
const VOLCANO_LAVA := {"brush": WorldSim.Brush.LAVA, "amount": 0.3, "radius_m": 7.0}
## Wetland (over the spell's 12 s): marsh per simulated second at the centre (full marsh within about 5 s, the
## ragged edge last), the soil and ground water fill, and the ground settles a little into hollows (BRUSH_PARAMS)
## where the marsh's ground water wells up as shallow pools (eco.glsl, up to about 12 cm).
const WETLAND := {"brush": WorldSim.Brush.WETLAND, "amount": 0.027}
## Rootbind (over the spell's 10 s): roots per simulated second at the centre. Rooted soil dissolves 85 % less,
## and rooted banks stand up to about 65 degrees (bare wet banks slump to 33) and give way slowly.
const ROOTBIND := {"brush": WorldSim.Brush.ROOTBIND, "amount": 0.032}
## Rootbind cast on water: the bridge's width and how long it takes to grow (WorldSim.add_bridge).
const BRIDGE := {"width_m": 5.0, "duration": 12.0}

## M8, Mission 2 (docs/story.md): the Stillness's ash wind (AshWind), not a spell. A front `half_width_m` wide on
## each side of its path and half as deep, moving `speed` m per game second during the storm (Mission 2 sets it
## so the storm lasts 90 s: about 1.5). On exposed land (brush.glsl, AshWind.exposure()) it lays `amount` ash per
## simulated second at full strength (less under life), wilts growth by `wilt` per simulated second and dries the soil
## hard (1.6 times the ash rate), which also stops the soil's own growth. A point spends about 100 simulated seconds
## under its core. M8 integration, tuned on the real world: unbroken, a front takes fields down to about half their
## life, past the 60% they must keep; broken on a Wetland they stay above it but visibly hurt; rain on them shelters
## them while it soaks. Rain-soaked soil (moisture over ~0.9), water, marsh and bound roots (Rootbind's; not the
## half-strength roots old growth grows by itself) shelter the ground. Crossing sheltered ground costs the front
## `absorb` of its strength per game second (down to `min_strength`).
const ASH_WIND := {"brush": WorldSim.Brush.ASH_WIND, "amount": 0.006, "wilt": 0.0105, "half_width_m": 34.0,
	"speed": 1.47, "absorb": 0.05, "min_strength": 0.4}

## Not spells, but the same kind of water: a weather shower (per unit of intensity; Weather) and the sacred
## site's awakening (Main), both soakings now rather than floods.
const SHOWER := {"brush": WorldSim.Brush.RAIN, "amount": 0.00008, "duration": 7.5}
const SITE_AWAKENING := {"brush": WorldSim.Brush.RAIN, "amount": 0.00022, "duration": 12.0}

## Extra per-brush parameters (p0, p1 in brush.glsl), by WorldSim.Brush value:
##   RAIN: ash washed off per meter of rain (a share of the ash)
##   LIFE: soil moisture the seed brings
##   WETLAND: meters per simulated second the marsh settles into hollows
const BRUSH_PARAMS := {
	WorldSim.Brush.RAIN: [5.0, 0.0],
	WorldSim.Brush.LIFE: [0.3, 0.0],
	WorldSim.Brush.WETLAND: [0.004, 0.0],
}

## The living world's rates (eco.glsl and erosion.glsl), per simulated second unless noted.
const SIM := {
	# Life
	"growth": 0.045,      # life growth on ideal ground (a living front creeps out about 8 m a game minute)
	"wilt": 0.01,         # life lost under full stress (dry, buried in ash, drowned)
	# Water and soil
	"infil": 0.0009,      # m/s dry soil drinks (falls to 0 as it saturates)
	"soil": 0.03,         # m of water that saturates the soil (moisture 0 -> 1)
	"dry": 0.00018,       # soil moisture lost in full sun on bare, dead ground (a soaking lasts minutes)
	"evap": 0.00003,      # m/s open water evaporates in full sun (a 5 cm puddle lasts a few game minutes)
	"perc": 0.00004,      # m/s wet soil drains into the ground water at saturation (and puddles on it seep)
	"gw": 0.5,            # m of water that fills the ground water (0 -> 1)
	"capil": 0.004,       # how fast the ground water lifts the soil toward 0.8 x its level
	"gw_flow": 0.004,     # ground water exchange with neighbours
	# Ash, marsh, fire
	"scour": 0.05,        # ash removed per (m/s of flow) under running water
	"drift": 0.00003,     # dusting of drifting ash on dead, dry, gentle land (x100 in from ashier neighbours)
	"marsh_rate": 0.004,  # marsh spread along saturated ground
	"fire_rate": 0.4,     # chance per second that dry growth next to fire or lava catches
	# Erosion (PlanetSim, live)
	"capacity": 0.7,
	"dissolve": 0.03,     # (generation uses 0.35: live, a brook cuts a gully about 1 m deep over a few minutes)
	"deposit": 0.3,
	"evap_share": 0.0,    # proportional evaporation in erosion.glsl (eco.glsl evaporates by the sun now)
	"flow_decay": 0.05,   # flow_texture: running average of the discharge over ~20 simulated s (~3 game s)
	"marsh_hold": 0.7,    # share of the outflow marsh holds back (pools)
	"root_bind": 0.85,    # share of the dissolving roots prevent
	"bank_slump": true,   # banks of streams and pools steeper than wet_talus_deg slump (every 4th step; rooted ones hold to ~65)
	"wet_talus_deg": 33.0,
}
