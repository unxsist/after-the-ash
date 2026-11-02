class_name SpellDefs
extends RefCounted
## The spells of Milestone 2, the four elements, and (Milestone 6) the totems and actions of the bar's
## second group. Shared by the caster, the spell bar, effects and audio, so every part agrees on ids,
## costs and look. See the plan of milestone 2 and m6.md ("Worship and mana").

enum Element { TIDE, STONE, EMBER, BLOOM }

const ELEMENT_NAMES := {Element.TIDE: "Tide", Element.STONE: "Stone", Element.EMBER: "Ember", Element.BLOOM: "Bloom"}
## Signature colours (UI accents, effect tints, target rings).
const ELEMENT_COLORS := {
	Element.TIDE: Color(0.36, 0.72, 0.95),
	Element.STONE: Color(0.78, 0.66, 0.48),
	Element.EMBER: Color(1.0, 0.54, 0.16),
	Element.BLOOM: Color(0.5, 0.78, 0.3),
}

## id -> definition. radius_m: area of effect on the ground (exactly what the aim shows). reach_m (M7): how far
## from Liora she can cast it, measured along the surface; farther clicks send her there first. duration_s:
## how long it keeps working (0 = instant, -1 = permanent). cost: mana. hotkey: number key.
##
## Milestone 7 (the plan of milestone 7, "Spells and targeting"): the bar groups the elements so that every
## neighbour shares one (Tide 1-3, Bloom 3-5, Stone 5-7): Rain, Spring, Wetland, Seed, Rootbind, Uplift,
## Volcano. Mana is one pool fed mostly by worship (about 1 mana/s over a day, more at dawn and dusk and
## during a Call to Prayer), so rain and seed cost about ten seconds of it and can be cast often, the combos
## a little saving, and uplift and the volcano a minute or more (most of the orb).
const SPELLS := {
	&"rain": {
		"name": "Rain", "elements": [Element.TIDE], "cost": 12.0, "radius_m": 20.0, "reach_m": 40.0, "duration_s": 15.0,
		"hotkey": KEY_1, "icon": "res://assets/ui/spells/rain.png",
		"text": "A soft rain soaks the ground. The ash darkens and drinks, puddles gather in the hollows, and rain after rain the water starts to run.",
	},
	&"spring": {
		"name": "Spring", "elements": [Element.TIDE, Element.STONE], "cost": 50.0, "radius_m": 5.0, "reach_m": 40.0, "duration_s": -1.0,
		"hotkey": KEY_2, "icon": "res://assets/ui/spells/spring.png",
		"text": "Opens a spring in the rock. Its water never stops, and finds its own way to the sea.",
	},
	&"wetland": {
		"name": "Wetland", "elements": [Element.TIDE, Element.BLOOM], "cost": 30.0, "radius_m": 16.0, "reach_m": 35.0, "duration_s": 12.0,
		"hotkey": KEY_3, "icon": "res://assets/ui/spells/wetland.png",
		"text": "Calls up a marsh of reeds and still pools. It holds its water, and life grows fast around it.",
	},
	&"seed": {
		"name": "Seed", "elements": [Element.BLOOM], "cost": 10.0, "radius_m": 14.0, "reach_m": 25.0, "duration_s": 0.0,
		"hotkey": KEY_4, "icon": "res://assets/ui/spells/seed.png",
		"text": "Plants life. It takes root on damp ground free of ash, and withers on dry ash.",
	},
	&"rootbind": {
		"name": "Rootbind", "elements": [Element.STONE, Element.BLOOM], "cost": 28.0, "radius_m": 14.0, "reach_m": 40.0, "duration_s": 10.0,
		"hotkey": KEY_5, "icon": "res://assets/ui/spells/rootbind.png",
		"text": "Roots knit the soil together so the water can't wash it away. Cast on water, they grow a bridge from the shore.",
	},
	&"uplift": {
		"name": "Uplift", "elements": [Element.STONE], "cost": 60.0, "radius_m": 40.0, "reach_m": 60.0, "duration_s": 10.0,
		"hotkey": KEY_6, "icon": "res://assets/ui/spells/uplift.png",
		"text": "Slowly raises the land into a broad rise. Turn rivers aside, or lift new ground from the shallows.",
	},
	&"volcano": {
		"name": "Volcano", "elements": [Element.STONE, Element.EMBER], "cost": 90.0, "radius_m": 26.0, "reach_m": 60.0, "duration_s": 28.0,
		"hotkey": KEY_7, "icon": "res://assets/ui/spells/volcano.png",
		"text": "Wakes fire beneath the ground. Lava burns what it touches and cools into dark new land, even out into the sea.",
	},
}

const ORDER: Array[StringName] = [&"rain", &"spring", &"wetland", &"seed", &"rootbind", &"uplift", &"volcano"]

## Milestone 6: the "Totems" group on the bar. Totems are placed like spells (aim, click: Liora casts,
## then Village.add_totem(kind, dir)); an action (`action: true`) happens at once and then cools down
## (cooldown_s, in game seconds). `color` replaces the element colour. M7: keys 8, 9 and 0; totems have a
## reach like spells, Call to Prayer has none (it goes out from Liora).
const TOTEMS := {
	&"totem_prayer": {
		"name": "Prayer Totem", "kind": &"prayer", "cost": 40.0, "radius_m": 5.0, "reach_m": 25.0, "hotkey": KEY_8,
		"icon": "res://assets/ui/spells/totem_prayer.png", "color": Color(1.0, 0.8, 0.42),
		"text": "Raise a carved totem. Villagers stop by to pray during the day, and worship near it is stronger.",
	},
	&"totem_build": {
		"name": "Build Here", "kind": &"build", "cost": 20.0, "radius_m": 8.0, "reach_m": 25.0, "hotkey": KEY_9,
		"icon": "res://assets/ui/spells/totem_build.png", "color": Color(0.72, 0.86, 0.5),
		"text": "Mark good ground. New homes and fields go up near it.",
	},
	&"call_prayer": {
		"name": "Call to Prayer", "action": true, "cost": 0.0, "radius_m": 0.0, "hotkey": KEY_0,
		"cooldown_s": 240.0, "duration_s": 60.0,
		"icon": "res://assets/ui/spells/call_prayer.png", "color": Color(1.0, 0.86, 0.5),
		"text": "Everyone leaves their work and gathers to pray at the nearest shrine or totem: a great surge of mana, but no work gets done meanwhile.",
	},
}

const TOTEM_ORDER: Array[StringName] = [&"totem_prayer", &"totem_build", &"call_prayer"]

const MANA_MAX := 100.0

## Milestone 6 spell feel: `windup` slows Liora's gather by this factor (1 = 0.86 s before the light
## leaves the staff), `power` sizes the glyph, streak and impact flash, `shake` is the camera shake at the
## impact (0..1, before distance falloff).
const FEEL := {
	&"rain": {"windup": 1.0, "power": 0.85, "shake": 0.04},
	&"spring": {"windup": 1.1, "power": 0.95, "shake": 0.22},
	&"seed": {"windup": 0.85, "power": 0.7, "shake": 0.05},
	&"wetland": {"windup": 1.1, "power": 0.95, "shake": 0.06},
	&"rootbind": {"windup": 1.2, "power": 1.0, "shake": 0.16},
	&"uplift": {"windup": 1.3, "power": 1.2, "shake": 0.32},
	&"volcano": {"windup": 1.6, "power": 1.6, "shake": 0.45},
	&"totem_prayer": {"windup": 0.9, "power": 0.8, "shake": 0.06},
	&"totem_build": {"windup": 0.9, "power": 0.75, "shake": 0.05},
}

## Mana sources (Caster.add_mana, mana_gained): worship is the main one, the living world a trickle.
const SOURCES: Array[StringName] = [&"worship", &"life", &"wellspring"]
const SOURCE_NAMES := {&"worship": "Worship", &"life": "The living world", &"wellspring": "Wellsprings"}
const SOURCE_COLORS := {
	&"worship": Color(1.0, 0.82, 0.45),
	&"life": Color(0.55, 0.85, 0.35),
	&"wellspring": Color(0.45, 0.8, 1.0),
}


## M7: how far from Liora a spell or totem can land, along the surface (0 = anywhere: actions).
static func reach_of(id: StringName) -> float:
	return float(def_of(id).get("reach_m", 0.0))


static func feel(id: StringName) -> Dictionary:
	return FEEL.get(id, {"windup": 1.0, "power": 1.0, "shake": 0.1})


## Any id on the bar (spell, totem or action).
static func has(id: StringName) -> bool:
	return SPELLS.has(id) or TOTEMS.has(id)


## The definition of a spell, totem or action ({} if unknown).
static func def_of(id: StringName) -> Dictionary:
	if SPELLS.has(id):
		return SPELLS[id]
	return TOTEMS.get(id, {})


static func is_totem(id: StringName) -> bool:
	return TOTEMS.has(id) and not bool(TOTEMS[id].get("action", false))


static func is_action(id: StringName) -> bool:
	return bool(def_of(id).get("action", false))


static func color_of(id: StringName) -> Color:
	var def := def_of(id)
	if def.has("color"):
		return def["color"]
	var els: Array = def["elements"]
	var c: Color = ELEMENT_COLORS[els[0]]
	if els.size() > 1:
		c = c.lerp(ELEMENT_COLORS[els[1]], 0.5)
	return c


## The element whose sounds a spell uses (its first); totems and actions sound like Bloom.
static func element_of(id: StringName) -> Element:
	var els: Array = def_of(id).get("elements", [Element.BLOOM])
	return els[0]
