class_name FirstRain
extends RefCounted
## "The First Rain" (the plan of milestone 5): the guided first mission, about a quarter of an hour of
## learning by doing. The echo of the fallen god wakes, Liora walks to the shrine, rain falls on the
## terraced fields, seeds take root, a spring opens on the hill, the green climbs the slope from the
## fields to the stones, the land around them comes alive and the site awakens. On screen the heroine is always "Liora", never "the heroine".
##
## M8 (docs/story.md, "Mission 1, revised"): the green has to be the player's work. A slope waypoint counts once it
## lives *and* a Seed, Rain or Wetland of hers landed by it (a spring's brook alone doesn't lead the green up), and
## the climb is never skipped. The site wakes when life she caused surrounds the ring of stones: every quarter of
## the ring on land needs life and one of her casts near it (RING_ARCS), so the brook of a spring placed below the
## ring doesn't wake it by itself. At the awakening the echo adds a hint for Mission 4: something hidden in a tree.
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
## M8: a slope waypoint or a quarter of the ring counts only with one of her casts this close to it (m): life she
## caused, not a brook's.
const CAUSE_REACH := {&"seed": 18.0, &"rain": 22.0, &"wetland": 20.0}
## M8: the ring of stones in quarters (RING_ARCS arcs of 12 / RING_ARCS ring points). Each on land needs mean life
## ARC_LIFE and one of her casts near its middle, and the ring as a whole the site's threshold.
const RING_ARCS := 4
const ARC_LIFE := 0.4
## The day runs at this speed during the mission (a full day is 8 minutes at speed 1): from the morning
## descent, a typical run ends in the golden late afternoon instead of the dark.
const DAY_SPEED := 0.25
## Ground is damp enough for seeds above this moisture (or this wetness).
const DAMP := 0.2
const WET := 0.05

## Lines by key in the shared script (assets/narrative/lines.json, written by the narrative part,
## which also gives each line its speaker and an {emotion} tag for the voice). Here: key -> [speaker,
## fallback text], used when the script lacks the key. Keys marked "mission" are the mission's own
## additions, not yet in the script. Speakers: echo (the fallen god), keeper (the Shrine Keeper),
## elder, child, gatherer.
const LINES := {
	"arrival.1": ["echo", "…you hear me, little flame?"],
	"arrival.2": ["echo", "This world was green once. Then the sky broke, and ash fell like snow."],
	"arrival.3": ["echo", "Nothing grows in the ash. The water sleeps, and your people wait."],
	"arrival.4": ["echo", "But you carry the Bloom, Liora. Where you walk, life remembers itself."],
	"arrival.5": ["echo", "Your people have gathered at the shrine by the sacred tree. Will you go to them?"],
	"shrine.go.1": ["echo", "Click on the ground to walk there. Follow the column of light to the shrine."],
	"shrine.meet.1": ["keeper", "Ah, there you are, Liora! The tree said you would come."],
	"shrine.meet.2": ["keeper", "Our fields are dry and the wells are low. The little ones drink more dust than water."],
	"shrine.meet.3": ["keeper", "They say you can call the rain, Liora. Will you show an old woman?"],
	"rain.intro.1": ["echo", "Your gifts hang on the vine at the bottom of the screen. The first of them is Rain."],
	"rain.intro.2": ["echo", "Choose Rain from the vine below, or press 1. Then click on the dry fields, where the light stands."],
	"rain.cast.1": ["echo", "Yes, like that. Now watch the water. It always knows the way down."],
	"rain.cast.2": ["keeper", "Rain! Real rain! Look at it run between the furrows!"],
	"rain.done.1": ["keeper", "The fields are drinking. Bless you, Liora."],
	"rain.done.2": ["gatherer", "Ha! Mud on my feet again. I missed mud."],
	"seed.intro.1": ["echo", "Wet ground is waiting ground. Give it something to hold on to."],
	"seed.intro.2": ["echo", "Choose Seed from the vine, or press 4. Then click the damp earth near the fields."],
	"seed.cast.1": ["child", "Look! Little leaves! They came up so fast!"],
	"seed.cast.2": ["elder", "Hmph. In my day, seeds took a whole season to do that. I suppose I'll allow it."],
	"seed.cast.3": ["child", "Liora, do it again! Over there, where it's still grey!"],
	"seed.done.1": ["gatherer", "Green on the terraces! I'll fetch the big baskets. Well, soon."],
	"hill.intro.1": ["echo", "Look up, past the village. On that hill sleeps a great stone face. Something of me sleeps with it."],
	"hill.intro.2": ["elder", "The hill of the fallen one? Nobody climbs up there. The ash is thick, and the stones… hum."],
	"hill.spring.1": ["echo", "A spring never runs dry. Choose Spring, or press 2, and open one high on the hill."],
	"hill.spring_done.1": ["echo", "Yes. Let it find its way down. Where water goes, life can follow."],  # mission
	"hill.slope.1": ["echo", "Now lead the green up the slope, from the fields to the stones. Plant where the water runs."],  # mission
	"hill.slope_done.1": ["keeper", "Look, up the hill! A green road, all the way to the old stones!"],  # mission
	"hill.intro.3": ["echo", "Lead life up the hill to the ring of stones. Rain on the slopes, then sow Seed where the ground is wet."],
	"hill.life1.1": ["gatherer", "The green is climbing! I've never seen the hill this colour."],
	"hill.life2.1": ["echo", "Closer. I can feel the roots reaching for me."],
	"hill.life3.1": ["child", "The stones are glowing! Is it waking up? Is it?"],
	"hill.life3.2": ["keeper", "Hush, little one. Listen."],
	"awakening.1": ["echo", "…ah. I remember the light."],
	"awakening.2": ["echo", "I was a gardener once. I sang rain onto small worlds and watched them bloom."],
	"awakening.3": ["echo", "Then I fell. Everything I had grown was buried in what was left of me."],
	"awakening.4": ["echo", "The ash on this world is my ash. I am sorry, little flame."],
	"awakening.5": ["echo", "When I fell, I held one spark close. Perhaps that is why you can hear me."],
	"awakening.6": ["echo", "Liora. Your people named you \"my light\". They named you well."],
	"awakening.7": ["echo", "There is more of me, asleep in other places. Wake me, and I will remember the rest."],
	"awakening.8": ["echo", "I hid something once, in a tree… I cannot remember which. Not yet."],  # M8
	"awakening.end.1": ["keeper", "The stones are singing. In all my years, I never once heard them sing."],
	"awakening.end.2": ["elder", "Hmph. Well. Thank you, Liora. Don't tell anyone I got misty."],
	"awakening.end.3": ["child", "Can we wake up another one? Please? Tomorrow?"],
	"hint.shrine.1": ["echo", "Click anywhere on the land, and Liora will walk there. The shrine waits in the light."],
	"hint.shrine.2": ["echo", "Lost? Look for the arrow at the edge of the screen. It points the way."],
	"hint.shrine.guide": ["echo", "Come. I will guide your steps this once."],  # mission
	"hint.camera.1": ["echo", "Drag the land to turn the world, and use the wheel to come closer or rise higher."],
	"hint.rain.1": ["echo", "Your gifts hang on the vine at the bottom of the screen. Rain is the first. Press 1 to choose it."],
	"hint.rain.2": ["echo", "With Rain chosen, click on the dry fields beside the village. The column of light marks them."],
	"hint.rain.miss": ["echo", "The rain fell far from the fields. Call it again, over the light."],  # mission
	"hint.rain.guide": ["echo", "There, below the village. I have readied the rain for you."],  # mission
	"hint.seed.1": ["echo", "Seeds take root only on damp ground, free of ash. Plant where the rain has fallen."],
	"hint.seed.2": ["echo", "Seed is the fourth gift on the vine. Press 4, then click near the wet fields."],
	"hint.seed.3": ["echo", "On dry ash, seeds wither. If the ground has dried, bring the rain again first."],
	"hint.seed.guide": ["echo", "Here, by the fields. The seed is ready in your hand."],  # mission
	"hint.hill.1": ["echo", "The more life grows around the ring of stones, the closer it comes to waking. Your goals show how far."],
	"hint.hill.2": ["echo", "Water runs downhill. Rain high on the slope, and it will carry life down with it."],
	"hint.hill.3": ["echo", "Seeds wither on dry ash. Rain first, then sow where the ground is dark and wet."],
	"hint.hill.4": ["echo", "A spring keeps the ground wet for good. Press 2 and open one near the top of the hill."],
	"hint.hill.slope": ["echo", "Plant a seed by the light. Each living patch reaches for the next."],  # mission
	"hint.hill.bare": ["echo", "Life must circle the stones. This side is still bare."],  # mission
	"hint.hill.brook": ["echo", "The brook greens its own banks. The stones want life you plant yourself, all the way round."],  # M8
	"hint.hill.climb": ["echo", "The brook found its own way down. Now plant the green beside it, up the slope."],  # M8
	"hint.mana.1": ["echo", "Not enough mana yet. The orb at the end of the vine fills again while you wait."],
	"hint.mana.2": ["echo", "Your people's prayers become your mana. Stay near them while they pray, and the light finds you faster."],
	"mission.complete.text": ["", "The hill is green and the stones sing again. The first echo of the fallen god is awake."],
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
	if heroine and heroine.has_method("is_moving"):
		return not heroine.call("is_moving")  # M7: walking, running or gliding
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


## The barest stretch of the ring on land (for a hint and its marker): the middle of the quarter furthest from
## counting (M8: bare, or green without her hand), else the barest ring point.
func barest_ring_point() -> Vector3:
	var best := Vector3.ZERO
	var low := INF
	for a in ring_arcs():
		if a.land and not a.ok and a.score < low:
			low = a.score
			best = a.mid
	if best != Vector3.ZERO:
		return best
	best = site_dir
	for k in 12:
		var p := ring_point(k)
		if data.height_at(p) <= 0.6:
			continue
		var l := data.surface_at(p).g
		if l < low:
			low = l
			best = p
	return best


## M8: the ring of stones in quarters: [{mid (dir: its middle ring point on land), land (most of it on land),
## life (mean), cast (one of her casts near it), ok, score (0..1 toward ok)}].
func ring_arcs() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var per := 12 / RING_ARCS
	for a in RING_ARCS:
		var life := 0.0
		var land := 0
		var mid := Vector3.ZERO
		for j in per:
			var p := ring_point(a * per + j)
			if data.height_at(p) <= 0.4:
				continue
			land += 1
			life += data.surface_at(p).g
			if mid == Vector3.ZERO or j == per / 2:
				mid = p
		var on_land := land * 2 > per
		life = life / maxf(land, 1)
		var cast := on_land and caused(mid)
		var ok := not on_land or (life >= ARC_LIFE and cast)
		out.append({mid = mid if mid != Vector3.ZERO else ring_point(a * per + per / 2), land = on_land, life = life,
			cast = cast, ok = ok, score = 1.0 if ok else minf(life / ARC_LIFE, 1.0) * (1.0 if cast else 0.5)})
	return out


## M8: every quarter of the ring on land lives by her hand, and the ring as a whole reaches the site's threshold.
func ring_ready() -> bool:
	for a in ring_arcs():
		if not a.ok:
			return false
	return site_life() >= site_threshold()


## Quarters of the ring green without her hand (a spring's brook below it): for a hint.
func ring_green_uncaused() -> int:
	var n := 0
	for a in ring_arcs():
		if a.land and not a.cast and a.life >= ARC_LIFE:
			n += 1
	return n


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


## Latches every slope waypoint that has come alive by her hand (a Seed, Rain or Wetland near it); returns the
## share reached (1 when there is none).
func slope_progress() -> float:
	if slope_points.is_empty():
		return 1.0
	for i in slope_points.size():
		if not _slope_reached.has(i) and mean_around(slope_points[i], SLOPE_RADIUS, 1) >= SLOPE_LIFE and caused(slope_points[i]):
			_slope_reached[i] = true
	return float(_slope_reached.size()) / slope_points.size()


## One of her life-giving casts landed near `dir` during the mission (M8: life she caused, not a brook's).
func caused(dir: Vector3) -> bool:
	for id: StringName in CAUSE_REACH:
		if not d.casts_near(id, dir, CAUSE_REACH[id]).is_empty():
			return true
	return false


## Slope waypoints that live but weren't her doing (a spring's brook): for a hint.
func slope_green_uncaused() -> int:
	var n := 0
	for i in slope_points.size():
		if not _slope_reached.has(i) and mean_around(slope_points[i], SLOPE_RADIUS, 1) >= SLOPE_LIFE:
			n += 1
	return n


## The lowest waypoint still bare (where the marker stands).
func next_slope_point() -> Vector3:
	for i in slope_points.size():
		if not _slope_reached.has(i):
			return slope_points[i]
	return slope_points[slope_points.size() - 1] if not slope_points.is_empty() else site_dir


func site_state() -> StringName:
	return site.get("state") if site else &"awake"


## M8: the quarters' progress (each 0..1 toward life by her hand), held under full until the ring is ready.
func site_progress() -> float:
	if site_state() != &"dormant":
		return 1.0
	if ring_ready():
		return 1.0
	var acc := 0.0
	var n := 0
	for a in ring_arcs():
		if a.land:
			acc += a.score
			n += 1
	var p := acc / maxf(n, 1)
	return minf(p, 0.5 + 0.47 * clampf(site_life() / site_threshold(), 0.0, 1.0))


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


## M8 integration: the sacred tree recovers as life returns, a step at a time (at once when a journey continues).
func _tree_heals(to: float, secs := 7.0) -> void:
	var v: Variant = d.main.get("village") if d.main else null
	if v and v.has_method("set_tree_decline"):
		v.call("set_tree_decline", to, 0.0 if d.resuming else secs)


func _arrival() -> MissionStep:
	var s := MissionStep.new(&"arrival")
	s.on_enter = func() -> void:
		_started_at = d.clock
		_tree_heals(Opening.TREE_DECLINE, 0.0)
		d.slow_day(DAY_SPEED)
		d.lock_spells(SpellDefs.ORDER)
		d.hold_heroine = true
		if d.resuming:
			return  # a continued journey: she stays where she was
		if heroine and shrine_distance() < SHRINE_REACH + 2.0:
			# Main placed her at the shrine (no arrival hook): begin a short walk away from it.
			var spot := arrival_spot(village, data)
			if spot != Vector3.ZERO:
				d.note(&"arrival", "heroine moved to the arrival spot (%.0f m from the shrine)" % _dist(spot, shrine_dir))
				heroine.call("place", spot, shrine_dir * data.radius - spot * data.radius)
		elif heroine and heroine.get("_state") == &"walk":
			# Mid-stroll on her own: she stops and waits for the player.
			heroine.call("place", heroine.get("dir"), heroine.get("facing"))
		if heroine:
			heroine.call("set_idle_spot", heroine.get("dir"))
	# A breath after the descent to take in the village before the voice comes.
	var keys := arrival_keys(main.get("opening_said") if main else null)
	s.intro = [{wait = 1.5}] + lines(keys)
	if keys.size() < ARRIVAL.size():
		d.note(&"arrival", "the opening said the rest: %s" % ", ".join(keys))
	return s


## M8 opening: the arrival's lines, leaving out what the opening already said (Main's `opening_said`): its last line
## is arrival.1, and its memory of the fall says arrival.2 in two parts (opening.2 and opening.3). Whole when the
## opening was skipped before them or didn't play (Continue, --no-intro).
const ARRIVAL := ["arrival.1", "arrival.2", "arrival.3", "arrival.4", "arrival.5"]
const SAID_AS := {"arrival.2": "opening.3"}


static func arrival_keys(said: Variant) -> Array:
	var heard: PackedStringArray = said if said is PackedStringArray else PackedStringArray()
	return ARRIVAL.filter(func(k: String) -> bool: return not (k in heard or String(SAID_AS.get(k, "")) in heard))


func _walk_shrine() -> MissionStep:
	var s := MissionStep.new(&"walk_shrine")
	s.objective = "Walk Liora to the shrine"
	s.marker = func() -> Vector3: return _ground(shrine_dir, 4.0)
	s.marker_label = "Shrine"
	s.brief = lines(["shrine.go.1"])
	s.on_active = func() -> void: _walk_from = maxf(shrine_distance(), SHRINE_REACH + 1.0)
	s.progress = func() -> float: return 1.0 - clampf((shrine_distance() - SHRINE_REACH) / (_walk_from - SHRINE_REACH), 0.0, 1.0)
	s.done = func() -> bool: return heroine == null or shrine_distance() <= SHRINE_REACH
	s.hints = [
		{after = 18.0, idle = 12.0, when = standing, lines = lines(["hint.shrine.1"]),
			toast = "Click the ground near the shrine to send Liora there"},
		{after = 36.0, idle = 14.0, when = standing, lines = lines(["hint.camera.1"])},
		{after = 50.0, idle = 14.0, when = standing, lines = lines(["hint.shrine.2"])},
		{after = 75.0, idle = 20.0, when = standing, lines = lines(["hint.shrine.guide"]), action = _guide_walk},
	]
	s.toast = "Liora reaches the shrine"
	s.on_done = func() -> void:
		d.hold_heroine = false
		if heroine and not shrine_spots.is_empty():
			heroine.call("set_idle_spot", shrine_spots[0])
	s.outro = lines(["shrine.meet.1", "shrine.meet.2", "shrine.meet.3"])
	return s


func _rain_fields() -> MissionStep:
	var s := MissionStep.new(&"rain_fields")
	s.on_enter = func() -> void: d.unlock_spell(&"rain")
	s.intro = lines(["rain.intro.1", "rain.intro.2"])
	s.objective = "Bring rain to the terraced fields"
	s.marker = func() -> Vector3: return _ground(field.center, 3.0) if not field.is_empty() else Vector3.INF
	s.marker_label = "Terraced fields"
	s.on_active = func() -> void:
		_rain_at = -1.0
		d.highlight_spell(&"rain")
	s.done = func() -> bool: return _rain_at >= 0.0 or field.is_empty()
	s.hints = [
		{after = 14.0, when = func() -> bool: return d.caster.selected != &"rain", lines = lines(["hint.rain.1"]),
			action = func() -> void: d.highlight_spell(&"rain")},
		{after = 14.0, when = func() -> bool: return d.caster.selected == &"rain", lines = lines(["hint.rain.2"])},
		{after = 50.0, idle = 15.0, lines = lines(["hint.rain.guide"]), action = _guide_rain},
	]
	s.on_done = func() -> void:
		d.clear_highlight(&"rain")
		_tree_heals(0.72)
	s.outro = lines(["rain.cast.1"]) + [
		{until = fields_wet, max = 14.0},
		{toast = "Rain falls on the fields"},
	] + lines(["rain.cast.2", "rain.done.1"]) + [{bark = "rain.done.2"}]
	return s


func _seed_fields() -> MissionStep:
	var s := MissionStep.new(&"seed_fields")
	s.on_enter = func() -> void: d.unlock_spell(&"seed")
	s.intro = lines(["seed.intro.1", "seed.intro.2"])
	s.objective = "Plant seeds on the damp ground by the fields"
	s.marker = func() -> Vector3: return _ground(field.center, 3.0) if not field.is_empty() else Vector3.INF
	s.marker_label = "Damp ground"
	s.on_active = func() -> void:
		_seed_pos = Vector3.ZERO
		d.highlight_spell(&"seed")
	s.done = func() -> bool: return _seed_pos != Vector3.ZERO or field.is_empty()
	s.hints = [
		{after = 14.0, when = func() -> bool: return d.caster.selected != &"seed", lines = lines(["hint.seed.2"]),
			action = func() -> void: d.highlight_spell(&"seed")},
		{after = 35.0, idle = 10.0, when = func() -> bool: return not is_damp(field.center), lines = lines(["hint.seed.3"]),
			action = func() -> void: d.caster.select(&"rain"), repeat = 60.0},
		{after = 55.0, idle = 15.0, when = func() -> bool: return is_damp(field.center), lines = lines(["hint.seed.guide"]),
			action = _guide_seed},
	]
	s.on_done = func() -> void:
		d.clear_highlight(&"seed")
		_tree_heals(0.56)
	s.outro = [
		{wait = 2.5},
		{until = func() -> bool: return mean_around(_seed_pos.normalized(), 5.0, 1) > minf(_seed_life0 + 0.2, 0.9), max = 16.0},
		{toast = "Life takes root"},
	] + lines(["seed.cast.1", "seed.cast.2"]) + [{bark = "seed.cast.3"}, {bark = "seed.done.1"}]
	return s


func _spring_hill() -> MissionStep:
	var s := MissionStep.new(&"spring_hill")
	s.on_enter = func() -> void:
		# Show the way: the village below, the hill and its stones above.
		var c := _village_dir()
		var span := _dist(c, site_dir)
		d.nudge_camera(c.slerp(site_dir, 0.62), clampf(span * 1.35, 90.0, 240.0), MissionDirector.heading_toward(c, site_dir), 1.2)
	s.intro = lines(["hill.intro.1", "hill.intro.2", "hill.spring.1"])
	s.objective = "Open a spring on the hill below the stones"
	s.marker = func() -> Vector3: return _ground(spring_spot, 3.0)
	s.marker_label = "Spring"
	s.on_active = func() -> void:
		_spring_pos = Vector3.ZERO
		d.unlock_spell(&"spring")
	s.done = func() -> bool: return _spring_pos != Vector3.ZERO or site_state() != &"dormant"
	s.hints = [
		{after = 16.0, when = func() -> bool: return d.caster.selected != &"spring", lines = lines(["hint.hill.4"]),
			action = func() -> void: d.highlight_spell(&"spring")},
		{after = 50.0, idle = 15.0, lines = lines(["hint.hill.2"]), action = _guide_spring},
	]
	s.on_done = func() -> void:
		d.clear_highlight(&"spring")
		_tree_heals(0.42)
	s.outro = [
		{wait = 3.0},
		{toast = "A spring flows on the hill"},
	] + lines(["hill.spring_done.1"])
	return s


func _climb_slope() -> MissionStep:
	var s := MissionStep.new(&"climb_slope")
	# M8: never skipped because the slope is green already (a spring's brook greens it): she plants it herself.
	s.skip_if = func() -> bool: return slope_points.is_empty() or site_state() != &"dormant"
	s.intro = lines(["hill.slope.1"])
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
		{after = 12.0, idle = 6.0, when = func() -> bool: return _slope_reached.is_empty() and slope_green_uncaused() > 0,
			lines = lines(["hint.hill.climb"]), action = func() -> void: d.caster.select(&"seed")},
		{after = 20.0, idle = 12.0, lines = lines(["hint.hill.slope"]), action = func() -> void: d.caster.select(&"seed")},
		{after = 30.0, idle = 6.0, when = func() -> bool: return d.caster.mana < SpellDefs.SPELLS[&"seed"].cost,
			lines = lines(["hint.mana.1"])},
	]
	s.on_done = func() -> void: _tree_heals(0.28)
	s.toast = "The green reaches the stones"
	s.outro = lines(["hill.slope_done.1"])
	return s


func _green_hill() -> MissionStep:
	var s := MissionStep.new(&"green_hill")
	s.intro = lines(["hill.intro.3"])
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
	s.done = func() -> bool: return site_state() != &"dormant" or ring_ready()
	s.on_update = func(_dt: float) -> void:
		var p := site_progress()
		if p > _best_progress + 0.02:
			_best_progress = p
			_best_at = d.clock
		var marks := [0.25, 0.5, 0.75]
		var notes := ["The green climbs the hill", "Halfway to the stones", "The stones stir…"]
		var talk := [["hill.life1.1"], ["hill.life2.1"], ["hill.life3.1", "hill.life3.2"]]
		while _milestone < marks.size() and p >= marks[_milestone]:
			d.celebrate(notes[_milestone])
			if p < 1.0:
				d.say(lines(talk[_milestone]))
			_milestone += 1
	s.hints = [
		{after = 25.0, idle = 12.0, when = func() -> bool: return d.casts_near(&"seed", site_dir, HILL_REACH, d.clock - d.step_clock).is_empty(),
			lines = lines(["hint.hill.1"]), action = func() -> void: d.highlight_spell(&"seed")},
		{after = 30.0, idle = 6.0, when = func() -> bool: return d.caster.mana < SpellDefs.SPELLS[&"seed"].cost,
			lines = lines(["hint.mana.2"])},
		{after = 15.0, idle = 6.0, when = func() -> bool: return ring_green_uncaused() > 0, lines = lines(["hint.hill.brook"]),
			action = _guide_bare},
		{after = 50.0, idle = 10.0, when = func() -> bool: return d.clock - _best_at > 30.0, lines = lines(["hint.hill.2"])},
		{after = 70.0, idle = 10.0, repeat = 70.0, when = func() -> bool: return d.clock - _best_at > 45.0,
			lines = lines(["hint.hill.bare"]), action = _guide_bare},
	]
	s.on_done = func() -> void:
		GameUI.clear_marker(&"green_hill_bare")
		_tree_heals(0.14)
	return s


func _awakening() -> MissionStep:
	var s := MissionStep.new(&"awakening")
	s.on_enter = func() -> void:
		if site_state() == &"awake":
			return
		# The mission's one cinematic: frame the site from the village side while it wakes.
		# M8 sacred: from a little to the side and lower, or the column of light stands right in front of the god's face.
		var c := _village_dir().rotated(site_dir, deg_to_rad(-38.0))
		var toward := (site_dir - c).normalized()
		var focus := site_dir.rotated(site_dir.cross(toward).normalized(), 10.0 / data.radius)
		d.frame_camera(focus, 46.0, MissionDirector.heading_toward(c, site_dir), 2.0)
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
		_tree_heals(0.0, 9.0)
		d.release_camera()
		d.caster.enabled = true
		GameUI.set_hud_visible(true)
	# M8: after her name, the echo's hint at what it hid in a tree (Mission 4).
	s.outro = [{wait = 1.5}] + lines(["awakening.1", "awakening.2", "awakening.3", "awakening.4", "awakening.5",
		"awakening.6", "awakening.8", "awakening.7", "awakening.end.1", "awakening.end.2", "awakening.end.3"])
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
					d.hint_now("seed_dry", {lines = lines(["hint.seed.1"])})
			elif id == &"rain" and near_fields(pos, FIELD_REACH):
				d.caster.select.call_deferred(&"seed")
		&"spring_hill":
			if id == &"spring" and _dist(pos, site_dir) <= HILL_REACH:
				_spring_pos = pos
		&"climb_slope", &"green_hill":
			if id == &"seed" and _dist(pos, site_dir) <= HILL_REACH + 20.0 and not is_damp(pos):
				d.hint_now("climb_dry", {lines = lines(["hint.hill.3"])}, 25.0)


# --- Lines and summary ---------------------------------------------------------------------------

## Line entries for keys: speaker and fallback text from LINES (the director prefers the shared
## script's text and speaker when it has the key); villagers speak from where they would be.
func lines(keys: Array) -> Array:
	var out: Array = []
	for k: String in keys:
		var def: Array = LINES.get(k, ["echo", k])
		out.append({speaker = StringName(def[0]), key = k, text = def[1], at = place_of})
	return out


## Where a villager's voice comes from: the Keeper at her shrine, the others by the fields while the
## mission is there, else at the village heart. The echo is everywhere (Vector3.INF).
func place_of(speaker: StringName) -> Vector3:
	match speaker:
		&"echo", &"":
			return Vector3.INF
		&"keeper":
			return _ground(shrine_dir, 1.6)
	var step := d.current.id if d.current else &""
	if not field.is_empty() and step in [&"rain_fields", &"seed_fields"]:
		return _ground(field.center, 1.6)
	return _ground(_village_dir(), 1.6)


## For the mission complete screen: a line of story and short "Label: value" rows.
func summary() -> Dictionary:
	var mins := maxi(int(round((d.clock - _started_at) / 60.0)), 1)
	var tribe: Node = main.get("tribe")
	var people: int = (tribe.get("_agents") as Array).size() if tribe and tribe.get("_agents") is Array else 0
	var rows: Array = ["Time: %d min" % mins, "Spells cast: %d" % d.casts.size()]
	if people > 0:
		rows.append("People: %d" % people)
	return {
		title = TITLE,
		subtitle = d.text_of({key = "mission.complete.text", text = LINES["mission.complete.text"][1]}),
		lines = rows,
		unlock_note = "New spells: Wetland, Rootbind, Uplift and Volcano",
	}
