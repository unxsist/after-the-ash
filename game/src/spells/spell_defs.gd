class_name SpellDefs
extends RefCounted
## The spells of Milestone 2 and the four elements. Shared by the caster, the spell bar, effects and
## audio, so every part agrees on ids, costs and look. See the plan of milestone 2.

enum Element { TIDE, STONE, EMBER, BLOOM }

const ELEMENT_NAMES := {Element.TIDE: "Tide", Element.STONE: "Stone", Element.EMBER: "Ember", Element.BLOOM: "Bloom"}
## Signature colours (UI accents, effect tints, target rings).
const ELEMENT_COLORS := {
	Element.TIDE: Color(0.36, 0.72, 0.95),
	Element.STONE: Color(0.78, 0.66, 0.48),
	Element.EMBER: Color(1.0, 0.54, 0.16),
	Element.BLOOM: Color(0.5, 0.78, 0.3),
}

## id -> definition. radius_m: area of effect on the ground. duration_s: how long it keeps working
## (0 = instant, -1 = permanent). cost: mana. hotkey: number key.
const SPELLS := {
	&"rain": {
		"name": "Rain", "elements": [Element.TIDE], "cost": 25.0, "radius_m": 34.0, "duration_s": 22.0,
		"hotkey": KEY_1, "icon": "res://assets/ui/spells/rain.png",
		"text": "A storm gathers and rains on the land. Water runs downhill, carves channels and washes the ash away.",
	},
	&"spring": {
		"name": "Spring", "elements": [Element.TIDE, Element.STONE], "cost": 60.0, "radius_m": 4.0, "duration_s": -1.0,
		"hotkey": KEY_2, "icon": "res://assets/ui/spells/spring.png",
		"text": "Opens a spring in the rock. Its water never stops, and finds its own way to the sea.",
	},
	&"seed": {
		"name": "Seed", "elements": [Element.BLOOM], "cost": 15.0, "radius_m": 14.0, "duration_s": 0.0,
		"hotkey": KEY_3, "icon": "res://assets/ui/spells/seed.png",
		"text": "Plants life. It takes root on damp ground free of ash, and withers on dry ash.",
	},
	&"uplift": {
		"name": "Uplift", "elements": [Element.STONE], "cost": 35.0, "radius_m": 40.0, "duration_s": 10.0,
		"hotkey": KEY_4, "icon": "res://assets/ui/spells/uplift.png",
		"text": "Slowly raises the land into a broad rise. Turn rivers aside, or lift new ground from the shallows.",
	},
	&"volcano": {
		"name": "Volcano", "elements": [Element.STONE, Element.EMBER], "cost": 80.0, "radius_m": 26.0, "duration_s": 28.0,
		"hotkey": KEY_5, "icon": "res://assets/ui/spells/volcano.png",
		"text": "Wakes fire beneath the ground. Lava burns what it touches and cools into dark new land, even out into the sea.",
	},
}

const ORDER: Array[StringName] = [&"rain", &"spring", &"seed", &"uplift", &"volcano"]

const MANA_MAX := 100.0


static func color_of(id: StringName) -> Color:
	var els: Array = SPELLS[id]["elements"]
	var c: Color = ELEMENT_COLORS[els[0]]
	if els.size() > 1:
		c = c.lerp(ELEMENT_COLORS[els[1]], 0.5)
	return c
