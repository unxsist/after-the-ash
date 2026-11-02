class_name FirstRain
extends RefCounted
## "The First Rain" (the plan of milestone 5): the guided first mission, about a quarter of an hour of
## learning by doing. The echo of the fallen god wakes, Liora walks to the shrine, rain falls on the
## terraced fields, seeds take root, a spring opens on the hill, the green climbs the slope from the
## fields to the stones, the land around them comes alive and the site awakens. On screen the heroine is always "Liora", never "the heroine".
##
## Lines: keys in the shared script (assets/narrative/lines.json); LINES holds the speaker and the
## fallback text for each, so the mission plays (with placeholder words) before the script exists.

const TITLE := "The First Rain"
## The heroine counts as at the shrine within this distance of a shrine spot (m).
const SHRINE_REACH := 8.0
## A rain counts when it lands this close to a field spot; seeds a little farther out (m).
const FIELD_REACH := 18.0
const SEED_REACH := 24.0
## A spring counts on the hill within this distance of the site (m).
const HILL_REACH := 55.0
## Main's test for the site: mean life of 12 points on a ring of this radius (m) above this level.
## Where some of those points lie in the sea (a coastal hill), the mission asks for SITE_LAND_LIFE on
## the land points instead, and wakes the site itself (site_threshold()).
const SITE_RING := 30.0
const SITE_THRESHOLD := 0.45
const SITE_LAND_LIFE := 0.6
## The slope from the fields to the stones: a waypoint every SLOPE_STEP metres; it counts once the mean
## life around it (SLOPE_RADIUS) reaches SLOPE_LIFE.
const SLOPE_STEP := 9.0
const SLOPE_RADIUS := 4.0
const SLOPE_LIFE := 0.35
## The day runs at this speed during the mission (a full day is 8 minutes at speed 1): from the morning
## descent, a typical run ends in the golden late afternoon instead of the dark.
const DAY_SPEED := 0.25
## Ground is damp enough for seeds above this moisture (or this wetness).
const DAMP := 0.2
const WET := 0.05

## key -> [speaker, fallback text]. Speakers: echo (the fallen god), keeper (the Shrine Keeper), elder, child.
const LINES := {
	"first_rain.arrival.1": ["echo", "…Liora. Little flame. You hear me. After so long, someone hears me."],
	"first_rain.arrival.2": ["echo", "This world burned. The sky fell as ash, and the green went to sleep beneath it."],
	"first_rain.arrival.3": ["echo", "But your people still keep their fire, and you carry a spark of what I was."],
	"first_rain.arrival.4": ["echo", "Go to the shrine. The Keeper has waited for you."],
	"first_rain.shrine.1": ["keeper", "Liora! You are awake. The ancestors kept you a long time."],
	"first_rain.shrine.2": ["keeper", "Look at the fields: the soil cracks like old bark, and the well gives only mud."],
	"first_rain.shrine.3": ["keeper", "Our songs ask for rain. Perhaps the sky will listen to you."],
	"first_rain.rain.1": ["echo", "The sky still remembers how to weep. Call to it."],
	"first_rain.rain.2": ["echo", "Take Rain from the stones below, then touch the terraced fields."],
	"first_rain.rain_done.1": ["echo", "Watch it run. Water finds the low places, and carries the ash away."],
	"first_rain.rain_done.2": ["keeper", "Rain! Do you smell it? The earth is breathing again!"],
	"first_rain.seed.1": ["echo", "Wet earth is waiting earth. Give it something to hold."],
	"first_rain.seed.2": ["echo", "Seed is the green stone. Plant it where the rain has fallen."],
	"first_rain.seed_done.1": ["child", "Grandfather, look! Little leaves, all by themselves!"],
	"first_rain.seed_done.2": ["elder", "Not by themselves, child. Liora called them, and someone is listening to us again."],
	"first_rain.hill.1": ["echo", "Look up, little flame. On the hill, where the old stones stand… that is where I fell."],
	"first_rain.hill.2": ["echo", "Rain passes, and the hill dries in the wind. Open a spring there: its water never stops."],
	"first_rain.spring_done.1": ["echo", "Yes. Let it find its way down. Where water goes, life can follow."],
	"first_rain.slope.1": ["echo", "Now lead the green up the slope, from the fields to the stones. Plant where the water runs."],
	"first_rain.slope_done.1": ["keeper", "Look, up the hill! A green road, all the way to the old stones!"],
	"first_rain.climb.1": ["echo", "Closer. Now wrap the stones in life, on every side. Rain where the ground is dry."],
	"first_rain.climb_half.1": ["echo", "…warmth. I had forgotten warmth."],
	"first_rain.awake.1": ["echo", "Ah… I can see again. Through the leaves. Through you."],
	"first_rain.awake.2": ["echo", "I kept this world green, once. When the fire came I gave everything to hold it, and I broke."],
	"first_rain.awake.3": ["echo", "Others like me sleep beneath the ash. Wake them, Liora. Wake the world."],
	"hint.walk_shrine.1": ["echo", "Touch the land where you wish to go, and your feet will follow."],
	"hint.walk_shrine.2": ["echo", "Come. I will guide your steps this once."],
	"hint.rain.select": ["echo", "Rain is the first stone, blue as deep water. Press 1, or touch it."],
	"hint.rain.aim": ["echo", "Now touch the fields, where the marker stands."],
	"hint.rain.miss": ["echo", "The rain fell far from the fields. Call it again, over the marker."],
	"hint.rain.guide": ["echo", "There, below the village. I have readied the rain for you."],
	"hint.seed.select": ["echo", "Seed is the green stone. Press 3, then touch the damp earth."],
	"hint.seed.dry": ["echo", "Seeds wither on dry ash. Plant where the rain has darkened the ground."],
	"hint.seed.dried": ["echo", "The ground has dried again. Call the rain once more, then plant."],
	"hint.seed.guide": ["echo", "Here, by the fields. The seed is ready in your hand."],
	"hint.spring.select": ["echo", "Spring is the stone of water and rock. Press 2, then touch the hillside."],
	"hint.spring.guide": ["echo", "Up there, on the slope below the stones."],
	"hint.slope.start": ["echo", "Plant a seed by the marker. Each living patch reaches for the next."],
	"hint.climb.start": ["echo", "Plant seeds around the stones, on every side. The spring's water helps them spread."],
	"hint.climb.dry": ["echo", "That ground is dry ash. Rain over the hill first, then plant."],
	"hint.climb.mana": ["echo", "Your strength returns as the world lives again. Wait a breath, and watch."],
	"hint.climb.stuck": ["echo", "Life must circle the stones. This side is still bare."],
}

var title := TITLE
var d: MissionDirector
var main: Node
var data: PlanetData
var village: Node
var heroine: Node3D
var site: Node3D
var site_dir := Vector3.ZERO

var shrine_dir := Vector3.ZERO
var shrine_spots: Array[Vector3] = []
## Fields: {center (dir), spots (dirs)}; `field` is the one nearest the hill (the marker's).
var fields: Array[Dictionary] = []
var field: Dictionary = {}
var spring_spot := Vector3.ZERO
## Waypoints from the marked field up to the stones' ring (directions).
var slope_points: Array[Vector3] = []
var _slope_reached := {}  # index -> true once it lived

var _walk_from := 0.0
var _rain_at := -1.0
var _rain_pos := Vector3.ZERO
var _seed_pos := Vector3.ZERO
var _seed_life0 := 0.0
var _spring_pos := Vector3.ZERO
var _milestone := 0
var _best_progress := 0.0
var _best_at := 0.0
var _stuck_dir := Vector3.ZERO
var _started_at := 0.0


func _init(director: MissionDirector) -> void:
	d = director
	main = d.main
	data = d.data
	village = main.get("village")
	heroine = main.get("heroine")
	site = main.get("site")
	site_dir = main.get("site_dir")
	_find_places()


# --- Places --------------------------------------------------------------------------------------

func _find_places() -> void:
	if village == null:
		return
	for p in village.call("pois_of", TribeDefs.Poi.SHRINE):
		shrine_spots.append((p.pos as Vector3).normalized())
	shrine_dir = Vector3.ZERO
	for rec in village.get("buildings"):
		if rec.id == "shrine":
			shrine_dir = rec.dir
	if shrine_dir == Vector3.ZERO and not shrine_spots.is_empty():
		shrine_dir = _mean(shrine_spots)
	# The terraced fields. FIELD spots also mark kitchen gardens and craft yards, so start from the
	# village's own field centres when it has them, else keep clusters of four or more spots (a terraced
	# field has six).
	var spots: Array[Vector3] = []
	for p in village.call("pois_of", TribeDefs.Poi.FIELD):
		spots.append((p.pos as Vector3).normalized())
	var centres: Variant = village.get("_field_spots")
	if centres is Array and not (centres as Array).is_empty():
		for c in centres:
			var cd: Vector3 = village.call("dir_at", c)
			var mine: Array = spots.filter(func(sp: Vector3) -> bool: return _dist(sp, cd) < 6.0)
			fields.append({center = cd, spots = mine if not mine.is_empty() else [cd]})
	else:
		for at in spots:
			var joined := false
			for f in fields:
				if (f.center as Vector3).angle_to(at) * data.radius < 7.0:
					f.spots.append(at)
					f.center = _mean(f.spots)
					joined = true
					break
			if not joined:
				fields.append({center = at, spots = [at]})
		fields = fields.filter(func(f: Dictionary) -> bool: return (f.spots as Array).size() >= 4)
	var best := INF
	for f in fields:
		var dist: float = (f.center as Vector3).angle_to(site_dir) * data.radius if site_dir != Vector3.ZERO else 0.0
		if dist < best:
			best = dist
			field = f
	if site_dir != Vector3.ZERO:
		spring_spot = _find_spring_spot()
		_find_slope()


## Waypoints along the great circle from the field toward the site, stopping short of the ring.
func _find_slope() -> void:
	if field.is_empty():
		return
	var a: Vector3 = field.center
	var axis := a.cross(site_dir).normalized()
	var end := _dist(a, site_dir) - (SITE_RING + 3.0)
	var along := 10.0
	while along <= end:
		var p := a.rotated(axis, along / data.radius)
		# Dry land only: seeds can't be planted in a pond or a river.
		if data.height_at(p) > 0.8 and data.surface2_at(p).g < 0.5:
			slope_points.append(p)
		along += SLOPE_STEP


## The spring's spot: on the slope just outside the stone ring, the highest ground on the side that
## faces the village (its water runs down toward the fields).
func _find_spring_spot() -> Vector3:
	var toward: Vector3 = (village.get("center") as Vector3).normalized()
	var best := site_dir
	var best_h := -INF
	for i in 9:
		var a := deg_to_rad(-60.0 + i * 15.0)
		var t := toward - site_dir * site_dir.dot(toward)
		var dirv := t.normalized().rotated(site_dir, a)
		var p := site_dir.rotated(site_dir.cross(dirv).normalized(), 25.0 / data.radius)
		var h := data.height_at(p)
		if h > best_h:
			best_h = h
			best = p
	return best.normalized()


## Where the heroine begins: a path spot near the plaza, a short walk (about 24 m) from the shrine.
static func arrival_spot(v: Node, planet: PlanetData) -> Vector3:
	if v == null:
		return Vector3.ZERO
	var heart: Vector3 = (v.get("center") as Vector3).normalized()
	var shrine := Vector3.ZERO
	for rec in v.get("buildings"):
		if rec.id == "shrine":
			shrine = rec.dir
	if shrine == Vector3.ZERO:
		return heart
	var best := Vector3.ZERO
	var best_score := INF
	for p in v.call("pois_of", TribeDefs.Poi.PATH):
		var at := (p.pos as Vector3).normalized()
		var ds := at.angle_to(shrine) * planet.radius
		var dh := at.angle_to(heart) * planet.radius
		if ds < 18.0 or ds > 32.0 or dh > 26.0 or planet.height_at(at) < 0.6:
			continue
		var score := absf(ds - 24.0) + dh * 0.3
		if score < best_score:
			best_score = score
			best = at
	if best == Vector3.ZERO:
		# Across the plaza from the shrine.
		var away := heart - shrine
		best = heart.rotated(heart.cross(away).normalized(), 8.0 / planet.radius) if away.length() > 1e-6 else heart
	return best.normalized()


static func _mean(dirs: Array) -> Vector3:
	var s := Vector3.ZERO
	for v in dirs:
		s += v
	return s.normalized()


func _ground(dir: Vector3, lift := 0.0) -> Vector3:
	return dir.normalized() * (data.radius + maxf(data.height_at(dir.normalized()), 0.0) + lift)


func _dist(a: Vector3, b: Vector3) -> float:
	return a.normalized().angle_to(b.normalized()) * data.radius


# --- World measures ------------------------------------------------------------------------------

func shrine_distance() -> float:
	if heroine == null or shrine_spots.is_empty():
		return 0.0
	var hd: Vector3 = heroine.get("dir")
	var best := INF
	for s in shrine_spots:
		best = minf(best, _dist(hd, s))
	return best


## Liora is not walking (a walk is progress, not idleness).
func standing() -> bool:
	return heroine == null or heroine.get("_state") != &"walk"


func near_fields(pos: Vector3, reach: float) -> bool:
	for f in fields:
		for s in f.spots:
			if _dist(pos, s) <= reach:
				return true
	return false


## Damp enough for seeds: moist or wet in the CPU copy, or rained on in the last 90 s.
func is_damp(pos: Vector3) -> bool:
	var dir := pos.normalized()
	if data.surface_at(dir).b >= DAMP or data.surface2_at(dir).g >= WET:
		return true
	return not d.casts_near(&"rain", dir, 26.0, d.clock - 90.0).is_empty()


## Mean of a surface channel (0 ash, 1 life, 2 moisture) over a small disc.
func mean_around(dir: Vector3, radius_m: float, channel: int) -> float:
	var acc: float = data.surface_at(dir)[channel]
	var tt := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := dir.cross(tt)
	for k in 8:
		var a := k * TAU / 8.0
		acc += data.surface_at((dir + (tt * cos(a) + b * sin(a)) * radius_m / data.radius).normalized())[channel]
	return acc / 9.0


func fields_wet() -> bool:
	if field.is_empty():
		return true
	# Water standing or running on the beds (surface2.g), not the soil's old moisture.
	var wet := 0
	for s in field.spots:
		if data.surface2_at(s).g >= 0.15:
			wet += 1
	return wet >= 2


## The same measure as Main's test for the site (12 points on a 30 m ring).
func site_life() -> float:
	if site_dir == Vector3.ZERO:
		return 0.0
	var life := 0.0
	for k in 12:
		life += data.surface_at(ring_point(k)).g / 12.0
	return life


func ring_point(k: int) -> Vector3:
	var t := site_dir.cross(Vector3.UP if absf(site_dir.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := site_dir.cross(t)
	var o := (t * cos(k * TAU / 12.0) + b * sin(k * TAU / 12.0)) * SITE_RING / data.radius
	return (site_dir + o).normalized()


## The barest stretch of the ring on land (for a hint and its marker).
func barest_ring_point() -> Vector3:
	var best := site_dir
	var low := INF
	for k in 12:
		var p := ring_point(k)
		if data.height_at(p) <= 0.6:
			continue
		var l := data.surface_at(p).g
		if l < low:
			low = l
			best = p
	return best


## How many of the ring's 12 points are land (life can't grow in the sea).
func ring_land() -> int:
	var n := 0
	for k in 12:
		if data.height_at(ring_point(k)) > 0.4:
			n += 1
	return n


## The ring life at which the site wakes: Main's 0.45, or less where the sea takes part of the ring.
func site_threshold() -> float:
	return minf(SITE_THRESHOLD, SITE_LAND_LIFE * ring_land() / 12.0)


## Latches every slope waypoint that has come alive; returns the share reached (1 when there is none).
func slope_progress() -> float:
	if slope_points.is_empty():
		return 1.0
	for i in slope_points.size():
		if not _slope_reached.has(i) and mean_around(slope_points[i], SLOPE_RADIUS, 1) >= SLOPE_LIFE:
			_slope_reached[i] = true
	return float(_slope_reached.size()) / slope_points.size()


## The lowest waypoint still bare (where the marker stands).
func next_slope_point() -> Vector3:
	for i in slope_points.size():
		if not _slope_reached.has(i):
			return slope_points[i]
	return slope_points[slope_points.size() - 1] if not slope_points.is_empty() else site_dir


func site_state() -> StringName:
	return site.get("state") if site else &"awake"


func site_progress() -> float:
	if site_state() != &"dormant":
		return 1.0
	return clampf(site_life() / site_threshold(), 0.0, 1.0)


# --- Steps ---------------------------------------------------------------------------------------

func build() -> Array[MissionStep]:
	var out: Array[MissionStep] = []
	out.append(_arrival())
	out.append(_walk_shrine())
	out.append(_rain_fields())
	out.append(_seed_fields())
	if site:
		out.append(_spring_hill())
		out.append(_climb_slope())
		out.append(_green_hill())
		out.append(_awakening())
	return out


func _arrival() -> MissionStep:
	var s := MissionStep.new(&"arrival")
	s.on_enter = func() -> void:
		_started_at = d.clock
		d.slow_day(DAY_SPEED)
		d.lock_spells(SpellDefs.ORDER)
		d.hold_heroine = true
		if heroine and shrine_distance() < SHRINE_REACH + 2.0:
			# Main placed her at the shrine (no arrival hook): begin a short walk away from it.
			var spot := arrival_spot(village, data)
			if spot != Vector3.ZERO:
				d.note(&"arrival", "heroine moved to the arrival spot (%.0f m from the shrine)" % _dist(spot, shrine_dir))
				heroine.call("place", spot, shrine_dir * data.radius - spot * data.radius)
		if heroine:
			heroine.call("set_idle_spot", heroine.get("dir"))
	# A breath after the descent to take in the village before the voice comes.
	s.intro = [{wait = 1.5}] + lines(["first_rain.arrival.1", "first_rain.arrival.2", "first_rain.arrival.3", "first_rain.arrival.4"])
	return s


func _walk_shrine() -> MissionStep:
	var s := MissionStep.new(&"walk_shrine")
	s.objective = "Walk Liora to the shrine"
	s.marker = func() -> Vector3: return _ground(shrine_dir, 4.0)
	s.marker_label = "Shrine"
	s.on_active = func() -> void: _walk_from = maxf(shrine_distance(), SHRINE_REACH + 1.0)
	s.progress = func() -> float: return 1.0 - clampf((shrine_distance() - SHRINE_REACH) / (_walk_from - SHRINE_REACH), 0.0, 1.0)
	s.done = func() -> bool: return heroine == null or shrine_distance() <= SHRINE_REACH
	s.hints = [
		{after = 18.0, idle = 12.0, when = standing, lines = lines(["hint.walk_shrine.1"]),
			toast = "Click the ground near the shrine to send Liora there"},
		{after = 60.0, idle = 25.0, when = standing, lines = lines(["hint.walk_shrine.2"]), action = _guide_walk},
	]
	s.toast = "Liora reaches the shrine"
	s.on_done = func() -> void:
		d.hold_heroine = false
		if heroine and not shrine_spots.is_empty():
			heroine.call("set_idle_spot", shrine_spots[0])
	s.outro = lines(["first_rain.shrine.1", "first_rain.shrine.2", "first_rain.shrine.3"], func() -> Vector3: return _ground(shrine_dir, 2.0))
	return s


func _rain_fields() -> MissionStep:
	var s := MissionStep.new(&"rain_fields")
	s.on_enter = func() -> void: d.unlock_spell(&"rain")
	s.intro = lines(["first_rain.rain.1", "first_rain.rain.2"])
	s.objective = "Bring rain to the terraced fields"
	s.marker = func() -> Vector3: return _ground(field.center, 3.0) if not field.is_empty() else Vector3.INF
	s.marker_label = "Terraced fields"
	s.on_active = func() -> void:
		_rain_at = -1.0
		d.highlight_spell(&"rain")
	s.done = func() -> bool: return _rain_at >= 0.0 or field.is_empty()
	s.hints = [
		{after = 14.0, when = func() -> bool: return d.caster.selected != &"rain", lines = lines(["hint.rain.select"]),
			action = func() -> void: d.highlight_spell(&"rain")},
		{after = 14.0, when = func() -> bool: return d.caster.selected == &"rain", lines = lines(["hint.rain.aim"])},
		{after = 50.0, idle = 15.0, lines = lines(["hint.rain.guide"]), action = _guide_rain},
	]
	s.on_done = func() -> void: d.clear_highlight(&"rain")
	s.outro = [
		{wait = 2.5},  # the light flies from Liora's staff to the clouds
		{until = fields_wet, max = 14.0},
		{toast = "Rain falls on the fields"},
	] + lines(["first_rain.rain_done.1"]) + lines(["first_rain.rain_done.2"], func() -> Vector3: return _ground(field.center, 1.5))
	return s


func _seed_fields() -> MissionStep:
	var s := MissionStep.new(&"seed_fields")
	s.on_enter = func() -> void: d.unlock_spell(&"seed")
	s.intro = lines(["first_rain.seed.1", "first_rain.seed.2"])
	s.objective = "Plant seeds on the damp ground by the fields"
	s.marker = func() -> Vector3: return _ground(field.center, 3.0) if not field.is_empty() else Vector3.INF
	s.marker_label = "Damp ground"
	s.on_active = func() -> void:
		_seed_pos = Vector3.ZERO
		d.highlight_spell(&"seed")
	s.done = func() -> bool: return _seed_pos != Vector3.ZERO or field.is_empty()
	s.hints = [
		{after = 14.0, when = func() -> bool: return d.caster.selected != &"seed", lines = lines(["hint.seed.select"]),
			action = func() -> void: d.highlight_spell(&"seed")},
		{after = 35.0, idle = 10.0, when = func() -> bool: return not is_damp(field.center), lines = lines(["hint.seed.dried"]),
			action = func() -> void: d.caster.select(&"rain"), repeat = 60.0},
		{after = 55.0, idle = 15.0, when = func() -> bool: return is_damp(field.center), lines = lines(["hint.seed.guide"]),
			action = _guide_seed},
	]
	s.on_done = func() -> void: d.clear_highlight(&"seed")
	var at_field := func() -> Vector3: return _ground(field.center, 1.5)
	s.outro = [
		{wait = 2.5},
		{until = func() -> bool: return mean_around(_seed_pos.normalized(), 5.0, 1) > minf(_seed_life0 + 0.2, 0.9), max = 16.0},
		{toast = "Life takes root"},
	] + lines(["first_rain.seed_done.1", "first_rain.seed_done.2"], at_field)
	return s


func _spring_hill() -> MissionStep:
	var s := MissionStep.new(&"spring_hill")
	s.on_enter = func() -> void:
		# Show the way: the village below, the hill and its stones above.
		var c := _village_dir()
		var span := _dist(c, site_dir)
		d.nudge_camera(c.slerp(site_dir, 0.62), clampf(span * 1.35, 90.0, 240.0), MissionDirector.heading_toward(c, site_dir), 1.2)
	s.intro = lines(["first_rain.hill.1", "first_rain.hill.2"])
	s.objective = "Open a spring on the hill below the stones"
	s.marker = func() -> Vector3: return _ground(spring_spot, 3.0)
	s.marker_label = "Spring"
	s.on_active = func() -> void:
		_spring_pos = Vector3.ZERO
		d.unlock_spell(&"spring")
	s.done = func() -> bool: return _spring_pos != Vector3.ZERO or site_state() != &"dormant"
	s.hints = [
		{after = 16.0, when = func() -> bool: return d.caster.selected != &"spring", lines = lines(["hint.spring.select"]),
			action = func() -> void: d.highlight_spell(&"spring")},
		{after = 50.0, idle = 15.0, lines = lines(["hint.spring.guide"]), action = _guide_spring},
	]
	s.on_done = func() -> void: d.clear_highlight(&"spring")
	s.outro = [
		{wait = 3.0},
		{toast = "A spring flows on the hill"},
	] + lines(["first_rain.spring_done.1"])
	return s


func _climb_slope() -> MissionStep:
	var s := MissionStep.new(&"climb_slope")
	# Where the fields lie close under the hill, their rain has greened the slope already.
	s.skip_if = func() -> bool: return slope_progress() >= 1.0 or site_state() != &"dormant"
	s.intro = lines(["first_rain.slope.1"])
	s.objective = "Lead the green up the slope to the stones"
	s.marker = func() -> Vector3: return _ground(next_slope_point(), 2.5) if not slope_points.is_empty() else Vector3.INF
	s.marker_label = "Plant here"
	s.progress = slope_progress
	s.on_active = func() -> void: d.highlight_spell(&"seed")
	s.done = func() -> bool: return slope_progress() >= 1.0 or site_state() != &"dormant"
	var reached := [0]
	s.on_update = func(_dt: float) -> void:
		# A soft sprout for every stretch of slope that comes alive.
		if _slope_reached.size() > reached[0]:
			reached[0] = _slope_reached.size()
			Sfx.play(&"sprout")
	s.hints = [
		{after = 20.0, idle = 12.0, lines = lines(["hint.slope.start"]), action = func() -> void: d.caster.select(&"seed")},
		{after = 30.0, idle = 6.0, when = func() -> bool: return d.caster.mana < SpellDefs.SPELLS[&"seed"].cost,
			lines = lines(["hint.climb.mana"])},
	]
	s.toast = "The green reaches the stones"
	s.outro = lines(["first_rain.slope_done.1"], func() -> Vector3: return _ground(shrine_dir, 2.0))
	return s


func _green_hill() -> MissionStep:
	var s := MissionStep.new(&"green_hill")
	s.intro = lines(["first_rain.climb.1"])
	s.objective = "Wrap the stones in life"
	s.marker = func() -> Vector3: return site.call("plaza_point") + site_dir * 6.0 if site.has_method("plaza_point") else _ground(site_dir, 6.0)
	s.marker_label = "The fallen god"
	s.progress = site_progress
	s.on_active = func() -> void:
		_milestone = 0
		_best_progress = site_progress()
		_best_at = d.clock
		d.highlight_spell(&"seed")
	# Done at the threshold; the awakening step frames the site first, then wakes it (unless Main's own
	# check got there first).
	s.done = func() -> bool: return site_state() != &"dormant" or site_life() >= site_threshold()
	s.on_update = func(_dt: float) -> void:
		var p := site_progress()
		if p > _best_progress + 0.02:
			_best_progress = p
			_best_at = d.clock
		var marks := [0.25, 0.5, 0.75]
		var notes := ["The green climbs the hill", "Halfway to the stones", "The stones stir…"]
		while _milestone < marks.size() and p >= marks[_milestone]:
			d.celebrate(notes[_milestone])
			if _milestone == 1:
				d.say(lines(["first_rain.climb_half.1"]))
			_milestone += 1
	s.hints = [
		{after = 25.0, idle = 12.0, when = func() -> bool: return d.casts_near(&"seed", site_dir, HILL_REACH, d.clock - d.step_clock).is_empty(),
			lines = lines(["hint.climb.start"]), action = func() -> void: d.highlight_spell(&"seed")},
		{after = 30.0, idle = 6.0, when = func() -> bool: return d.caster.mana < SpellDefs.SPELLS[&"seed"].cost,
			lines = lines(["hint.climb.mana"])},
		{after = 70.0, idle = 10.0, repeat = 70.0, when = func() -> bool: return d.clock - _best_at > 45.0,
			lines = lines(["hint.climb.stuck"]), action = _guide_bare},
	]
	s.on_done = func() -> void: GameUI.clear_marker(&"green_hill_bare")
	return s


func _awakening() -> MissionStep:
	var s := MissionStep.new(&"awakening")
	s.on_enter = func() -> void:
		if site_state() == &"awake":
			return
		# The mission's one cinematic: frame the site from the village side while it wakes.
		var c := _village_dir()
		var toward := (site_dir - c).normalized()
		var focus := site_dir.rotated(site_dir.cross(toward).normalized(), 14.0 / data.radius)
		d.frame_camera(focus, 62.0, MissionDirector.heading_toward(c, site_dir), -6.0)
		d.caster.enabled = false
		GameUI.set_hud_visible(false)
		GameUI.notify("The fallen god awakens", &"success")
	# A breath for the camera to settle on the stones before they wake.
	s.intro = [{wait = 2.5}]
	s.on_active = func() -> void:
		if site_state() == &"dormant":
			d.note(&"awakening", "site life %.2f: the site awakens" % site_life())
			site.call("awaken")
	s.done = func() -> bool: return site_state() == &"awake"
	s.on_done = func() -> void:
		d.release_camera()
		d.caster.enabled = true
		GameUI.set_hud_visible(true)
	s.outro = [{wait = 1.5}] + lines(["first_rain.awake.1", "first_rain.awake.2", "first_rain.awake.3"])
	return s


# --- Guidance (hint actions) ---------------------------------------------------------------------

func _guide_walk() -> void:
	heroine.call("walk_to", shrine_spots[0] if not shrine_spots.is_empty() else shrine_dir)


func _guide_rain() -> void:
	d.caster.select(&"rain")
	d.nudge_camera(field.center, 70.0)


func _guide_seed() -> void:
	d.caster.select(&"seed")
	d.nudge_camera(field.center, 60.0)


func _guide_spring() -> void:
	d.caster.select(&"spring")
	d.nudge_camera(spring_spot, 80.0, MissionDirector.heading_toward(_village_dir(), site_dir))


func _guide_bare() -> void:
	_stuck_dir = barest_ring_point()
	GameUI.world_marker(&"green_hill_bare", _ground(_stuck_dir, 3.0), "Bare ground")
	d.nudge_camera(_stuck_dir, 70.0, MissionDirector.heading_toward(_village_dir(), site_dir))


func _village_dir() -> Vector3:
	return (village.get("center") as Vector3).normalized() if village else site_dir


# --- Reactions to casts --------------------------------------------------------------------------

func on_cast(id: StringName, pos: Vector3) -> void:
	var step := d.current.id if d.current else &""
	match step:
		&"rain_fields":
			if id == &"rain":
				if near_fields(pos, FIELD_REACH):
					_rain_at = d.clock
					_rain_pos = pos
				else:
					d.hint_now("rain_miss", {lines = lines(["hint.rain.miss"])})
		&"seed_fields":
			if id == &"seed" and near_fields(pos, SEED_REACH):
				if is_damp(pos):
					_seed_pos = pos
					_seed_life0 = mean_around(pos.normalized(), 5.0, 1)
				else:
					d.hint_now("seed_dry", {lines = lines(["hint.seed.dry"])})
			elif id == &"rain" and near_fields(pos, FIELD_REACH):
				d.caster.select.call_deferred(&"seed")
		&"spring_hill":
			if id == &"spring" and _dist(pos, site_dir) <= HILL_REACH:
				_spring_pos = pos
		&"climb_slope", &"green_hill":
			if id == &"seed" and _dist(pos, site_dir) <= HILL_REACH + 20.0 and not is_damp(pos):
				d.hint_now("climb_dry", {lines = lines(["hint.climb.dry"])}, 25.0)


# --- Lines and summary ---------------------------------------------------------------------------

## Line entries for keys (speaker and fallback from LINES); `at` places villager voices.
func lines(keys: Array, at: Variant = null) -> Array:
	var out: Array = []
	for k: String in keys:
		var def: Array = LINES.get(k, ["echo", k])
		var l := {speaker = StringName(def[0]), key = k, text = def[1]}
		if at != null and def[0] != "echo":
			l.at = at
		out.append(l)
	return out


func summary() -> Dictionary:
	var secs := int(d.clock - _started_at)
	return {
		title = TITLE,
		lines = [
			"The fields drink again, and the hill of the fallen god is green.",
			"Time: %d min %02d s" % [secs / 60, secs % 60],
			"Spells cast: %d" % d.casts.size(),
			"New powers wake: Uplift and Volcano",
		],
		unlock_note = "New spells: Uplift and Volcano",
	}
