class_name TribeDefs
extends RefCounted
## Shared vocabulary of the tribe (Milestone 3): villager looks and animations, village places, and
## the daily rhythm. The village, the crowd and the heroine all use these ids. See the plan of milestone 3.

## Animation clips every villager has (baked into vertex animation textures, see the crowd renderer).
const ANIMS: Array[StringName] = [&"idle", &"walk", &"carry", &"chop", &"farm", &"pray", &"dance", &"sit"]

## Milestone 6 clips (the villagers v3 bake adds them). Until a clip exists, Crowd.play() uses its fallback.
const ANIMS_M6: Array[StringName] = [&"build", &"carry_pole", &"cheer", &"run", &"look_up", &"weary", &"lie"]
const CLIP_FALLBACK := {
	&"build": &"chop", &"carry_pole": &"carry", &"cheer": &"dance", &"run": &"walk",
	&"look_up": &"pray", &"weary": &"sit", &"lie": &"sit",
}

## Villager looks (one mesh each, sharing one skeleton and the animation clips).
const VARIANTS: Array[StringName] = [&"woman", &"man", &"elder_woman", &"elder_man", &"girl", &"boy"]

## Places in a village that people go to.
enum Poi {
	HUT,       ## a home: people sleep here at night (pos = in front of the door, facing = out of the door)
	FIRE,      ## the central fire: evening gatherings, dancing, storytelling
	SHRINE,    ## worship (feeds mana later)
	FIELD,     ## farming (pos = a spot in the field)
	WOODPILE,  ## wood is chopped and stacked here
	GROVE,     ## gathering at the edge of living trees
	WATER,     ## fetching water (a spring, river or shore)
	PATH,      ## a waypoint on the village paths (for walking routes)
	TOTEM,     ## Milestone 6: a placed totem (prayer: worship here; build: homes and fields go near it)
	SITE,      ## Milestone 6: a home or field under construction (builders work here)
	GRANARY,   ## Milestone 6: where the harvest is stored and food is fetched
}

## What people do through the day: local hour -> weights of activities (normalised when used).
## Activities: work (FIELD, WOODPILE, GROVE, WATER), worship (SHRINE), gather (FIRE), rest (HUT).
const SCHEDULE := [
	{"from": 5.5, "work": 0.2, "worship": 0.5, "gather": 0.1, "rest": 0.2},   # dawn prayer
	{"from": 7.5, "work": 0.8, "worship": 0.1, "gather": 0.05, "rest": 0.05},
	{"from": 12.0, "work": 0.5, "worship": 0.1, "gather": 0.3, "rest": 0.1},  # midday meal
	{"from": 14.0, "work": 0.8, "worship": 0.1, "gather": 0.05, "rest": 0.05},
	{"from": 18.0, "work": 0.1, "worship": 0.3, "gather": 0.6, "rest": 0.0},  # dusk at the fire
	{"from": 21.5, "work": 0.0, "worship": 0.0, "gather": 0.25, "rest": 0.75},
	{"from": 23.5, "work": 0.0, "worship": 0.0, "gather": 0.0, "rest": 1.0},  # night
]

## The Bloom tribe's palette (cloth, paint, ornaments). Other tribes get their own later.
const BLOOM_PALETTE := {
	"moss": Color(0.33, 0.45, 0.22),
	"leaf": Color(0.5, 0.66, 0.3),
	"cream": Color(0.9, 0.85, 0.72),
	"ochre": Color(0.78, 0.55, 0.24),
	"clay": Color(0.62, 0.36, 0.24),
	"bark": Color(0.34, 0.24, 0.17),
	"gold": Color(0.85, 0.66, 0.3),
	"blossom": Color(0.95, 0.78, 0.8),
}


static func schedule_at(hour: float) -> Dictionary:
	var cur: Dictionary = SCHEDULE[SCHEDULE.size() - 1]
	for s in SCHEDULE:
		if hour >= s.from:
			cur = s
	if hour < SCHEDULE[0].from:
		cur = SCHEDULE[SCHEDULE.size() - 1]
	return cur
