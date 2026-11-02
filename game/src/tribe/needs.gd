class_name TribeNeeds
extends RefCounted
## The tribe's needs economy (Milestone 6): water from wells and open water, food from the fields through
## the granary, and each person's water, food, mood and distress. Pure logic (no nodes), so the people
## harness can run it for many game days; Tribe owns one, feeds it the world and acts on what it reports.
##
## Units: a person's `water` and `food` run 0..1 (1 = just drank / ate) and fall by 1 per game day. Water
## is counted in person-days (what one adult drinks in a day), food in rations (what one adult eats in a
## day); children and elders need less (Population.thirst / appetite).
##
## Water: every WATER place is a well holding WELL_CAP person-days. It refills from the ground around it
## (life and moisture: healed, damp land holds water) and fast while that ground is wet (rain, a stream);
## people drinking draw it down, so a dry spell empties it. Open water (a river, a lake, a spring) near the
## village never runs dry while it flows.
## Food: the fields grow a standing crop at their yield (Village.field_yield(), rations per game day; when
## that gives nothing, an estimate from the life and moisture under the fields), farmers at work bring it
## into the granary, and people eat from the granary. Uncut crop and old stores slowly spoil.

const WELL_CAP := 40.0       ## person-days a well holds
const RECHARGE := 50.0       ## person-days per game day a well gains at aquifer 1
const RAIN_FILL := 4.0       ## while the ground around it is wet, a well fills this many times over per day
const DRINK_BELOW := 0.75    ## people drink when their water falls under this
const EAT_BELOW := 0.6       ## and eat when their food does
const CROP_DAYS := 1.5       ## the fields hold this many days of their yield before it spoils on the stalk
const HARVEST := 28.0        ## rations a farmer at work brings in per game day
const GLEAN := 0.35          ## share of a day's food people pick from the fields themselves, farmers or not
const STORE_DAYS := 8.0      ## the granary holds this many days of the tribe's food...
const STORE_MIN := 60.0      ## ...and at least this many rations
const SPOIL := 0.03          ## share of the granary lost per day
const FULL_FOOD_DAYS := 5.0  ## summary food = 1 at this many days of food in the granary
const FIELD_SPOT_YIELD := 2.0  ## fallback estimate: rations per day from one field spot at full health (World 1's village has 17)
const NEED_LOW := 0.25       ## under this a person is thirsty / hungry (weary, slow)

## Water sources: {xy: Vector2 (village plane), dir: Vector3, level, cap (person-days), open: bool,
## aquifer (0..1.5), wet (0..1)}.
var sources: Array[Dictionary] = []
var crop := 0.0
var store := 0.0
var store_cap := STORE_MIN
## Rations per game day the fields give right now.
var yield_per_day := 0.0
## What the tribe eats and drinks per game day (refreshed by tally()).
var consumption := 0.0
var drinking := 0.0
## Tribe-wide spirit (0..1, 0.5 neutral): miracles, births and Liora lift it, losses weigh on it.
var spirit := 0.5
## Totals over the tribe's life, and today's.
var births := 0
var losses := 0


# --- Water -------------------------------------------------------------------------------------------

func add_well(xy: Vector2, dir: Vector3, level_frac: float) -> void:
	sources.append({xy = xy, dir = dir, level = WELL_CAP * level_frac, cap = WELL_CAP, open = false,
		aquifer = 0.0, wet = 0.0})


func set_open_water(spots: Array) -> void:
	sources = sources.filter(func(s: Dictionary) -> bool: return not s.open)
	for sp: Dictionary in spots:
		sources.append({xy = sp.xy, dir = sp.dir, level = 1.0, cap = 1.0, open = true, aquifer = 1.0, wet = 1.0})


func has_open_water() -> bool:
	for s in sources:
		if s.open:
			return true
	return false


## Samples the ground around each well: life and moisture feed the aquifer, standing water (rain, a
## stream) fills it fast. `data` is a PlanetData (or a stand-in with surface_at / surface2_at).
func sample_wells(data: Object, radius_m: float) -> void:
	for s in sources:
		if s.open:
			continue
		var d: Vector3 = s.dir
		var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
		var b := d.cross(t)
		var life := 0.0
		var moist := 0.0
		var wet := 0.0
		var n := 0
		for ring: float in [0.0, 0.45, 1.0]:
			for k in (1 if ring == 0.0 else 8):
				var o := (t * cos(k * TAU / 8.0 + ring) + b * sin(k * TAU / 8.0 + ring)) * ring * 14.0 / radius_m
				var p := (d + o).normalized()
				var su: Color = data.surface_at(p)
				var s2: Color = data.surface2_at(p)
				life += su.g
				moist += su.b
				wet = maxf(wet, s2.g * (1.0 if ring < 0.9 else 0.7))
				n += 1
		s.aquifer = clampf(0.8 * life / n + 1.1 * moist / n, 0.0, 1.5)
		s.wet = wet


## Share of the wells' water left (0..1); 1 with open water near.
func water_fraction() -> float:
	if has_open_water():
		return 1.0
	var lv := 0.0
	var cap := 0.0
	for s in sources:
		lv += s.level
		cap += s.cap
	return lv / cap if cap > 0.0 else 0.0


## Person-days of water at hand (INF with open water).
func water_stock() -> float:
	if has_open_water():
		return INF
	var lv := 0.0
	for s in sources:
		lv += s.level
	return lv


func _draw_water(amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	if has_open_water():
		return amount
	var total := water_stock()
	if total <= 0.0:
		return 0.0
	var take := minf(amount, total)
	for s in sources:
		s.level = maxf(s.level - take * s.level / total, 0.0)
	return take


# --- Food --------------------------------------------------------------------------------------------

## Fallback yield (rations per game day) from the ground under the field spots: life and moisture.
static func estimate_yield(data: Object, field_dirs: Array) -> float:
	var y := 0.0
	for d: Vector3 in field_dirs:
		var su: Color = data.surface_at(d)
		y += FIELD_SPOT_YIELD * smoothstep(0.1, 0.55, su.g) * lerpf(0.35, 1.0, smoothstep(0.08, 0.45, su.b))
	return y


func food_days() -> float:
	return store / maxf(consumption, 1.0)


func food_fraction() -> float:
	return clampf(food_days() / FULL_FOOD_DAYS, 0.0, 1.0)


func _draw_food(amount: float) -> float:
	var take := clampf(amount, 0.0, store)
	store -= take
	return take


# --- The tick ----------------------------------------------------------------------------------------

## Advances the shared stores by dd game days: wells refill, the crop grows, farmers bring it in, the
## granary spoils a little.
func advance(dd: float, farmers: int) -> void:
	if dd <= 0.0:
		return
	for s in sources:
		if s.open:
			continue
		var fill := RECHARGE * float(s.aquifer) + RAIN_FILL * float(s.cap) * smoothstep(0.15, 0.5, float(s.wet))
		s.level = minf(float(s.cap), float(s.level) + dd * fill)
	var crop_cap := maxf(yield_per_day * CROP_DAYS, 0.0)
	crop += dd * yield_per_day
	if crop > crop_cap:
		crop = maxf(crop_cap, crop - dd * crop * 0.5)  # overripe: it spoils on the stalk
	var cut := minf(crop, dd * (farmers * HARVEST + consumption * GLEAN))
	crop -= cut
	store_cap = maxf(STORE_MIN, consumption * STORE_DAYS)
	store = minf(store + cut, store_cap)
	store -= store * SPOIL * dd
	spirit = move_toward(spirit, 0.5, dd * 0.6)


## What everyone eats and drinks per day (people: objects with `stage`).
func tally(people: Array) -> void:
	var eat := 0.0
	var drink := 0.0
	for p in people:
		eat += Population.appetite(p.stage)
		drink += Population.thirst(p.stage)
	consumption = eat
	drinking = drink


## One person's needs over dd game days (p: an object with water, food, mood, distress, stage, cause).
## Returns true when the person is in hard need (no water or no food at all).
func update_person(p: Object, dd: float, housed: bool) -> bool:
	if dd <= 0.0:
		return p.distress > 0.0
	p.water = maxf(p.water - dd, 0.0)
	p.food = maxf(p.food - dd, 0.0)
	if p.water < DRINK_BELOW:
		var want: float = (1.0 - p.water) * Population.thirst(p.stage)
		var got := _draw_water(want)
		p.water += (1.0 - p.water) * (got / want if want > 0.0 else 1.0)
	if p.food < EAT_BELOW:
		var want: float = (1.0 - p.food) * Population.appetite(p.stage)
		var got := _draw_food(want)
		p.food += (1.0 - p.food) * (got / want if want > 0.0 else 1.0)
	# The worst need rules: thirst or hunger pull everything down; a home and the tribe's spirit lift it.
	var need := minf(smoothstep(0.0, 0.5, p.water), smoothstep(0.0, 0.5, p.food))
	var target := (0.45 + (0.15 if housed else 0.0) + 0.4 * spirit) * lerpf(0.15, 1.0, need)
	p.mood = clampf(move_toward(p.mood, target, dd * 3.0), 0.0, 1.0)
	var hard: bool = p.water <= 0.01 or p.food <= 0.01
	if hard:
		p.distress += dd
		p.cause = &"thirst" if p.water <= 0.01 else &"hunger"
	else:
		p.distress = maxf(p.distress - dd * 1.5, 0.0)
	return hard


func save_state() -> Dictionary:
	var wells := []
	for s in sources:
		if not s.open:
			wells.append([s.xy.x, s.xy.y, s.level])
	return {crop = crop, store = store, spirit = spirit, births = births, losses = losses, wells = wells}


func load_state(d: Dictionary) -> void:
	crop = float(d.get("crop", crop))
	store = float(d.get("store", store))
	spirit = float(d.get("spirit", spirit))
	births = int(d.get("births", births))
	losses = int(d.get("losses", losses))
	for w: Array in d.get("wells", []):
		var xy := Vector2(w[0], w[1])
		for s in sources:
			if not s.open and (s.xy as Vector2).distance_to(xy) < 1.0:
				s.level = float(w[2])
