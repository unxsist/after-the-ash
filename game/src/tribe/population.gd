class_name Population
extends RefCounted
## Life stages of the Bloom (Milestone 6): ages in game days (a game day is 8 real minutes at speed 1),
## which crowd variant a person wears at each stage, and what each stage needs and endures.
##
##   toddler (newborn) -> child at 1.5 days -> adult at 5 days -> elder at 32 days -> returns to the earth
##   of old age somewhere between 38 and 48 days (rarely seen in one sitting, and gently).

const TODDLER_UNTIL := 1.5
const CHILD_UNTIL := 5.0
const ELDER_FROM := 32.0
const LIFESPAN_MIN := 38.0
const LIFESPAN_MAX := 48.0

## Adults' looks when a child grows up (girls; boys become men).
const WOMAN_LOOKS := [[&"woman", 0.5], [&"mother", 0.25], [&"gatherer", 0.25]]


static func stage_of(age: float) -> StringName:
	if age < TODDLER_UNTIL:
		return &"toddler"
	if age < CHILD_UNTIL:
		return &"child"
	if age < ELDER_FROM:
		return &"adult"
	return &"elder"


static func sex_of(variant: StringName, rng: RandomNumberGenerator) -> StringName:
	match variant:
		&"woman", &"mother", &"gatherer", &"girl", &"elder_woman", &"keeper", &"ilu", &"mimi", &"sela", &"nahla":  # M8: named villagers
			return &"f"
		&"man", &"boy", &"elder_man", &"oru":
			return &"m"
	return &"f" if rng.randf() < 0.5 else &"m"


static func stage_of_variant(variant: StringName) -> StringName:
	match variant:
		&"toddler":
			return &"toddler"
		&"girl", &"boy", &"mimi":
			return &"child"
		&"elder_woman", &"elder_man", &"keeper", &"ilu", &"oru":
			return &"elder"
	return &"adult"


## The look for a stage. Keeps the current one when it already fits (a keeper stays a keeper).
static func variant_for(stage: StringName, sex: StringName, current: StringName, rng: RandomNumberGenerator,
		has_variant: Callable) -> StringName:
	if current != &"" and stage_of_variant(current) == stage:
		return current
	var want: StringName
	match stage:
		&"toddler":
			want = &"toddler"
		&"child":
			want = &"girl" if sex == &"f" else &"boy"
		&"elder":
			want = &"elder_woman" if sex == &"f" else &"elder_man"
		_:
			if sex == &"m":
				want = &"man"
			else:
				var r := rng.randf()
				want = &"woman"
				for l in WOMAN_LOOKS:
					r -= float(l[1])
					if r <= 0.0:
						want = l[0]
						break
	if has_variant.call(want):
		return want
	# a crowd without that look: the nearest one it has
	for alt: StringName in [&"woman" if sex == &"f" else &"man", &"woman", &"man"]:
		if has_variant.call(alt):
			return alt
	return current


## An age (game days) for someone who already lives in the village at the start.
static func start_age(variant: StringName, rng: RandomNumberGenerator) -> float:
	match stage_of_variant(variant):
		&"toddler":
			return rng.randf_range(0.2, TODDLER_UNTIL - 0.1)
		&"child":
			return rng.randf_range(TODDLER_UNTIL, CHILD_UNTIL - 0.2)
		&"elder":
			return rng.randf_range(ELDER_FROM, ELDER_FROM + 8.0)
	return rng.randf_range(CHILD_UNTIL + 0.5, ELDER_FROM - 1.0)


static func lifespan(age: float, rng: RandomNumberGenerator) -> float:
	return maxf(rng.randf_range(LIFESPAN_MIN, LIFESPAN_MAX), age + rng.randf_range(6.0, 16.0))


## Food a person eats per day, in rations (one ration feeds an adult for a day).
static func appetite(stage: StringName) -> float:
	match stage:
		&"toddler":
			return 0.4
		&"child":
			return 0.65
		&"elder":
			return 0.8
	return 1.0


## Water a person drinks per day (person-days of water).
static func thirst(stage: StringName) -> float:
	match stage:
		&"toddler":
			return 0.6
		&"child":
			return 0.8
		&"elder":
			return 0.9
	return 1.0


## Days of a hard unmet need (no water or no food at all) a person endures before fading: the
## youngest and the elders first.
static func frailty(stage: StringName, rng: RandomNumberGenerator) -> float:
	var base := 3.0
	match stage:
		&"toddler":
			base = 2.0
		&"child":
			base = 2.4
		&"elder":
			base = 1.9
	return base + rng.randf_range(-0.2, 0.35)
