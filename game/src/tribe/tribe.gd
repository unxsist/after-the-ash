class_name Tribe
extends Node3D
## The living tribe (Milestone 3): villagers who follow TribeDefs.SCHEDULE through the day, walk between
## the village's places (Village.pois) and play the matching clip, drawn by a Crowd.
##
## Daily life: work at fields (farm), the woodpile (chop), the grove edge (chop) and the water (fetch),
## carrying baskets, wood and jars back; prayer kneeling before the shrine; gatherings at the fire (a
## ring of dancers circling it at dusk, the rest sitting around it, clapping); rest beside the hut by day
## and inside it at night, with a few keeping the fire.
##
## Agents live in the village's tangent plane (2D meters around the village centre, mapped onto the
## sphere), so steering, separation and slots are plain 2D. Decisions are event driven (when a task ends,
## or staggered after the schedule changes); the per-frame work is movement for walkers only, and ground
## heights are sampled a few agents per frame.
##
## API: setup(data, village, count), set_hour(h); step(dt) runs from _process unless `manual`.

const Poi := TribeDefs.Poi
const SEPARATION := 0.62  # m between walkers (children less)
const TURN_RATE := 4.0  # rad/s
const HEIGHT_EVERY := 6  # frames between ground samples per agent
const PATH_MIN := 9.0  # m: shorter trips walk straight
const FIRE_DANCE_R := 3.0
const FIRE_SIT_R := [4.6, 5.7, 6.8]
const DANCE_OMEGA := 0.11  # rad/s the dancing ring turns
## Who lives in the village (variant, share). Variants the crowd lacks are skipped.
const VARIANT_MIX := [[&"woman", 0.17], [&"man", 0.18], [&"elder_woman", 0.07], [&"elder_man", 0.07],
	[&"girl", 0.1], [&"boy", 0.1], [&"keeper", 0.04], [&"gatherer", 0.1], [&"mother", 0.09], [&"toddler", 0.08]]

## Emitted when setup() has spawned everyone (setup waits for Village.built if the village isn't ready).
signal populated
## Milestone 6 (the people part fills these in; see the plan of milestone 6):
signal born(person: Dictionary)          ## {name, variant, home, pos}
signal faded(person: Dictionary)         ## {name, variant, age, cause: &"thirst"|&"hunger"|&"age", pos}
signal needs_changed(summary: Dictionary)  ## see summary()

enum State { WALK, ACT, INSIDE }

var data: PlanetData
var village: Node
var crowd: Crowd
var hour := 12.0
var manual := false
## Seconds of simulated time so far (decisions, timers).
var clock := 0.0

var _agents: Array[Agent] = []
var _center := Vector3.UP
var _e1 := Vector3.RIGHT
var _e2 := Vector3.FORWARD
var _pois: Array[Dictionary] = []  # village POIs with plane coords (xy, f) and slot bookkeeping
var _by_type := {}  # Poi -> Array[int] (indices into _pois)
var _paths := PackedVector2Array()
var _path_links: Array[PackedInt32Array] = []
var _route_cache := {}
var _fire := -1
var _block := -1  # current SCHEDULE block
var _frame := 0
var _rng := RandomNumberGenerator.new()
var _grid := {}
var _stat := {}
var _village_ground := false
var _still_after := -1.0  # dev (--tribe-still=S): stop after S seconds, for crisp screenshots


class Agent:
	var h: int
	var variant: StringName
	var elder := false
	var child := false
	var toddler := false
	var speed := 1.0  # personal pace factor
	var size := 1.0  # personal height factor
	var home := -1  # HUT poi index
	var xy := Vector2.ZERO
	var heading := 0.0  # radians in the village plane (0 = +e1)
	var want_heading := 0.0
	var ground := 0.0  # smoothed ground height
	var ground_goal := 0.0
	var state := State.ACT
	var activity := &"rest"
	var clip := &"idle"
	var timer := 0.0
	var route := PackedVector2Array()
	var route_i := 0
	var goal_poi := -1
	var goal_slot := -1
	var on_arrive := &""  # what starts when the walk ends
	var load := 0  # carried load id while walking back
	var deliver_to := -1
	var ring_angle := 0.0  # FIRE: angle around the fire (dancers move along it)
	var ring_r := 0.0
	var dancer := false
	var night_owl := false
	var glance := 0.0
	var face := Vector2.ZERO  # direction to face on arrival (when not set by the place)
	var dirty := true  # transform needs uploading
	var base_speed := 1.0  # ground speed of the walk / carry clip at rate 1
	var hops := 0  # children at play: dashes left before they decide again
	var pace := 1.0  # walking speed multiplier for this trip (children at play run)
	var fade_t := 0.0  # seconds until a hut dissolve finishes (vanish: then hide; appear: then clear)
	var push := Vector2.ZERO  # cached separation (refreshed every other frame)
	var prefs := {}  # work kind -> weight


func _ready() -> void:
	_rng.seed = 1234
	_still_after = float(Shot.arg("tribe-still", "-1"))


func setup(p_data: PlanetData, p_village: Node, count: int) -> void:
	data = p_data
	village = p_village
	if (village.get("pois") as Array).is_empty() and village.has_signal("built"):
		await village.built
	_village_ground = village.has_method("ground_h") and village.has_method("local_of")
	crowd = Crowd.new()
	crowd.name = "Crowd"
	add_child(crowd)
	crowd.setup(maxi(64, count / 3 + 16))
	_read_village()
	var mix: Array = []
	for m in VARIANT_MIX:
		if crowd.has_variant(m[0]):
			mix.append(m)
	var mix_total := 0.0
	for m in mix:
		mix_total += float(m[1])
	var huts: Array = _by_type.get(Poi.HUT, [])
	for i in count:
		var r := _rng.randf() * mix_total
		var v: StringName = &"woman"
		for m in mix:
			r -= m[1]
			if r <= 0.0:
				v = m[0]
				break
		var a := Agent.new()
		a.variant = v
		a.elder = String(v).begins_with("elder") or v == &"keeper"
		a.child = v == &"girl" or v == &"boy" or v == &"toddler"
		a.toddler = v == &"toddler"
		a.speed = _rng.randf_range(0.9, 1.12)
		a.size = _rng.randf_range(0.94, 1.06)
		a.h = crowd.spawn(v)
		crowd.set_look(a.h, Crowd.random_look(v, _rng))
		a.home = huts[i % huts.size()] if not huts.is_empty() else -1
		a.night_owl = _rng.randf() < 0.04 and not a.child
		a.prefs = _work_prefs(a)
		a.heading = _rng.randf() * TAU
		a.want_heading = a.heading
		a.xy = _poi_xy(a.home) + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(1.0, 4.0) if a.home >= 0 else Vector2.ZERO
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		a.glance = _rng.randf_range(2.0, 9.0)
		_agents.append(a)
	_block = _block_of(hour)
	# start the day in progress: everyone already at (or on the way to) what the hour asks of them
	for a in _agents:
		_decide(a, true)
	set_process(true)
	populated.emit()


## Milestone 6: the tribe at a glance, for the HUD and the mission:
## {people, children, elders, homes_free, water (0..1), food (0..1 of a day's need, stores), mood (0..1),
##  thirsty, hungry, homeless, worshipping}
func summary() -> Dictionary:
	return {"people": _agents.size(), "children": 0, "elders": 0, "homes_free": 0, "water": 1.0, "food": 1.0,
		"mood": 1.0, "thirsty": 0, "hungry": 0, "homeless": 0, "worshipping": 0}


## Milestone 6: the crowd reacts to something at pos (kind: &"miracle" cheer, &"watch" gather to see Liora
## cast, &"flee" run from lava, &"rain" look up / dance in the first rain).
func react(_kind: StringName, _pos: Vector3, _radius := 30.0) -> void:
	pass


## Milestone 6: where devotion rises right now, for the mana motes: [{pos: Vector3, strength: float}].
func worshippers() -> Array:
	return []


## Milestone 6: everyone drops their work and gathers to pray at the nearest shrine or totem to pos.
func call_to_prayer(_pos: Vector3, _duration := 60.0) -> void:
	pass


func agent_count() -> int:
	return _agents.size()


func set_hour(h: float) -> void:
	hour = fposmod(h, 24.0)
	var b := _block_of(hour)
	if b != _block and _block >= 0:
		# the rhythm of the day changes: people finish up within a minute, not all at once
		for a in _agents:
			if a.state != State.WALK:
				a.timer = minf(a.timer, _rng.randf_range(0.5, 40.0))
	_block = b


func stats() -> Dictionary:
	var s := {}
	for a in _agents:
		var k := String(a.clip) if a.state != State.INSIDE else "inside"
		if a.state == State.WALK:
			k = "walk" if a.load == 0 else "carry"
		s[k] = s.get(k, 0) + 1
	return s


func _process(delta: float) -> void:
	if not manual and crowd:
		if _still_after >= 0.0 and clock >= _still_after:
			# dev: the tribe holds still before a screenshot (TAA has no motion vectors for the crowd's
			# vertex animation, so moving villagers smear at the shots' big time steps)
			crowd.clock_running = false
			return
		step(minf(delta, 0.1))


## Advances the tribe by dt seconds.
func step(dt: float) -> void:
	if crowd == null:
		return
	clock += dt
	_frame += 1
	if _frame % 2 == 0 or _grid.is_empty():
		_build_grid()
	for i in _agents.size():
		var a := _agents[i]
		match a.state:
			State.WALK:
				_walk(a, dt)
			State.ACT:
				_act(a, dt)
			State.INSIDE:
				if a.fade_t > 0.0:
					a.fade_t -= dt
					if a.fade_t <= 0.0:
						crowd.set_shown(a.h, false)
						crowd.set_flag(a.h, 2, false)
						a.xy = _poi_xy(a.home)
				a.timer -= dt
				if a.timer <= 0.0 and a.fade_t <= 0.0:
					_decide(a)
		if a.state == State.INSIDE:
			continue
		var moving := a.state == State.WALK or a.dancer
		if moving and (i + _frame) % HEIGHT_EVERY == 0:
			a.ground_goal = _height(a.xy)
		var settled := a.want_heading == a.heading and absf(a.ground - a.ground_goal) < 0.002
		a.ground = lerpf(a.ground, a.ground_goal, minf(1.0, dt * 8.0))
		if moving or not settled or a.dirty:
			crowd.set_xform(a.h, _xform(a))
			a.dirty = false


# --- decisions ----------------------------------------------------------------------------------------

func _block_of(h: float) -> int:
	var cur := TribeDefs.SCHEDULE.size() - 1
	for i in TribeDefs.SCHEDULE.size():
		if h >= TribeDefs.SCHEDULE[i].from:
			cur = i
	return cur


func _work_prefs(a: Agent) -> Dictionary:
	match a.variant:
		&"man":
			return {Poi.FIELD: 1.0, Poi.WOODPILE: 1.2, Poi.GROVE: 1.0, Poi.WATER: 0.3}
		&"woman":
			return {Poi.FIELD: 1.4, Poi.WOODPILE: 0.3, Poi.GROVE: 0.6, Poi.WATER: 1.0}
		&"elder_woman", &"elder_man":
			return {Poi.FIELD: 1.0, Poi.WOODPILE: 0.15, Poi.GROVE: 0.3, Poi.WATER: 0.4}
		&"keeper":
			return {Poi.FIELD: 0.6, Poi.WATER: 0.4}
		&"gatherer":
			return {Poi.FIELD: 0.7, Poi.WOODPILE: 0.4, Poi.GROVE: 1.5, Poi.WATER: 0.8}
		&"mother":
			return {Poi.FIELD: 1.3, Poi.WATER: 1.0}
		&"toddler":
			return {}
		_:
			return {Poi.FIELD: 0.8, Poi.WOODPILE: 0.2, Poi.GROVE: 0.6, Poi.WATER: 0.8}


## Picks what an agent does next and sends it there. warm = place it at once (setup).
func _decide(a: Agent, warm := false) -> void:
	var s: Dictionary = TribeDefs.schedule_at(hour)
	var w := {&"work": float(s.work), &"worship": float(s.worship), &"gather": float(s.gather), &"rest": float(s.rest)}
	if a.child:
		w[&"work"] *= 0.45
		w[&"gather"] = w[&"gather"] * 1.8 + 0.15 * float(s.work)
		w[&"worship"] *= 0.6
	elif a.elder:
		w[&"work"] *= 0.5
		w[&"worship"] *= 1.7
		w[&"gather"] *= 1.4
	if a.variant == &"keeper":
		w[&"worship"] = w[&"worship"] * 2.5 + 0.15  # the shrine keepers tend the shrine through the day
	if a.toddler:
		w[&"work"] = 0.0
	if a.night_owl and (hour >= 21.5 or hour < 5.5):
		w = {&"gather": 1.0}
	var total := 0.0
	for k in w:
		total += w[k]
	var r := _rng.randf() * total
	var act := &"rest"
	for k in w:
		r -= w[k]
		if r <= 0.0:
			act = k
			break
	a.activity = act
	_release(a)
	match act:
		&"work":
			_go_work(a, warm)
		&"worship":
			_go_poi(a, Poi.SHRINE, &"pray", _rng.randf_range(45.0, 100.0), warm)
		&"gather":
			if a.child and hour >= 7.0 and hour < 17.5 and _rng.randf() < 0.55:
				_go_play(a, warm)
			else:
				_go_fire(a, warm)
		_:
			_go_rest(a, warm)


func _go_work(a: Agent, warm: bool) -> void:
	var kinds := []
	var tot := 0.0
	for k in a.prefs:
		if not _free_pois(k).is_empty():
			kinds.append(k)
			tot += a.prefs[k]
	if kinds.is_empty():
		if _rng.randf() < 0.5:
			_go_fire(a, warm)
		else:
			_go_rest(a, warm)
		return
	var r := _rng.randf() * tot
	var kind: int = kinds[0]
	for k in kinds:
		r -= a.prefs[k]
		if r <= 0.0:
			kind = k
			break
	match kind:
		Poi.FIELD:
			_go_poi(a, Poi.FIELD, &"farm", _rng.randf_range(60.0, 160.0), warm)
		Poi.WOODPILE:
			_go_poi(a, Poi.WOODPILE, &"chop", _rng.randf_range(40.0, 100.0), warm)
		Poi.GROVE:
			_go_poi(a, Poi.GROVE, &"chop", _rng.randf_range(30.0, 70.0), warm)
		Poi.WATER:
			_go_poi(a, Poi.WATER, &"idle", _rng.randf_range(4.0, 8.0), warm)


func _go_poi(a: Agent, type: int, clip: StringName, duration: float, warm: bool) -> void:
	var cands := _free_pois(type)
	if cands.is_empty():
		_go_rest(a, warm)
		return
	# nearer places are likelier
	cands.sort_custom(func(x, y): return _poi_xy(x).distance_squared_to(a.xy) < _poi_xy(y).distance_squared_to(a.xy))
	var pi: int = cands[mini(int(pow(_rng.randf(), 2.0) * cands.size()), cands.size() - 1)]
	var slot := _take_slot(pi, a)
	var spot := _slot_xy(pi, slot)
	a.goal_poi = pi
	a.goal_slot = slot
	a.clip = clip
	a.timer = duration
	_travel(a, spot, &"act", warm)


func _go_fire(a: Agent, warm: bool) -> void:
	if _fire < 0:
		_go_rest(a, warm)
		return
	var dusk := hour >= 17.5 or hour < 5.5
	var dancing := dusk and not a.elder and _rng.randf() < (0.75 if a.child else 0.5) and _count_dancers() < 22
	if not dusk and a.child and _rng.randf() < 0.3 and _count_dancers() < 6:
		dancing = true  # children dance and play at the fire by day too
	if a.toddler:
		dancing = false  # too small for the ring: they sit with the others
	a.dancer = dancing
	a.goal_poi = _fire
	var fc := _poi_xy(_fire)
	if dancing:
		a.ring_r = FIRE_DANCE_R + _rng.randf_range(-0.25, 0.35) + (0.0 if a.child else 0.2)
		a.ring_angle = _free_angle(a.ring_r, 0.75)
		a.clip = &"dance"
		a.timer = _rng.randf_range(40.0, 120.0)
	else:
		var row := 0
		for i in FIRE_SIT_R.size():
			row = i
			if _ring_count(FIRE_SIT_R[i]) < int(TAU * FIRE_SIT_R[i] / 0.85):
				break
		a.ring_r = FIRE_SIT_R[row] + _rng.randf_range(-0.15, 0.15)
		a.ring_angle = _free_angle(a.ring_r, 0.85)
		a.clip = &"sit"
		a.timer = _rng.randf_range(40.0, 150.0)
	_travel(a, fc + Vector2.from_angle(a.ring_angle) * a.ring_r, &"fire", warm)


## Children chase about between the huts: quick dashes, short pauses.
func _go_play(a: Agent, warm: bool) -> void:
	if a.hops <= 0:
		a.hops = _rng.randi_range(4, 9)
	a.hops -= 1
	a.goal_poi = -1
	a.clip = &"idle"
	a.timer = _rng.randf_range(0.6, 2.5)
	var c := _poi_xy(_fire) if _fire >= 0 else a.xy
	var p := a.xy + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(4.0, 11.0)
	if p.distance_to(c) > 18.0:
		p = c + (p - c).normalized() * _rng.randf_range(7.0, 16.0)
	if p.distance_to(c) < FIRE_SIT_R[FIRE_SIT_R.size() - 1] + 1.0:
		p = c + (p - c).normalized() * (FIRE_SIT_R[FIRE_SIT_R.size() - 1] + 1.5)
	_travel(a, p, &"play", warm)


func _go_rest(a: Agent, warm: bool) -> void:
	if a.home < 0:
		a.clip = &"idle"
		a.timer = 20.0
		_travel(a, a.xy, &"act", warm)
		return
	var night := hour >= 21.0 or hour < 5.5
	var door := _poi_xy(a.home)
	if night and a.state == State.INSIDE and not warm:
		a.timer = _rng.randf_range(60.0, 240.0)  # still night: stay in
		return
	if night:
		a.goal_poi = a.home
		a.timer = _rng.randf_range(60.0, 240.0)
		_travel(a, door, &"inside", warm)
	else:
		# rest beside the door, sitting or standing about
		var side := Vector2.from_angle(_poi_f(a.home).angle() + PI * 0.5) * _rng.randf_range(-2.2, 2.2)
		a.goal_poi = -1
		a.face = _poi_f(a.home).rotated(_rng.randf_range(-0.6, 0.6))
		a.clip = &"sit" if _rng.randf() < 0.6 else &"idle"
		a.timer = _rng.randf_range(40.0, 110.0)
		_travel(a, door + side + _poi_f(a.home) * _rng.randf_range(0.8, 2.0), &"act", warm)


## Starts walking (or, when warm, appears there already busy, or part-way along the trip).
func _travel(a: Agent, target: Vector2, then: StringName, warm: bool) -> void:
	var was_inside := a.state == State.INSIDE and not warm
	a.on_arrive = then
	a.route = _route(a.xy, target)
	a.route_i = 0
	if warm:
		if _rng.randf() < 0.18 and a.route.size() > 0:
			# caught mid-walk
			var k := _rng.randi_range(0, a.route.size() - 1)
			var from := a.xy if k == 0 else a.route[k - 1]
			a.xy = from.lerp(a.route[k], _rng.randf())
			a.route_i = k
			a.state = State.WALK
			crowd.set_shown(a.h, true)
			_play_walk(a)
			a.ground = _height(a.xy)
			a.ground_goal = a.ground
			return
		a.xy = target
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		a.timer *= _rng.randf_range(0.2, 1.0)
		_arrive(a)
		return
	a.state = State.WALK
	crowd.set_shown(a.h, true)
	_play_walk(a)
	if was_inside:
		# out through the door
		crowd.appear(a.h, &"walk" if a.load == 0 else &"carry", a.speed * a.pace)
		a.fade_t = 0.65


func _arrive(a: Agent) -> void:
	a.route = PackedVector2Array()
	a.ground_goal = _height(a.xy)
	a.dirty = true
	match a.on_arrive:
		&"inside":
			a.state = State.INSIDE
			crowd.vanish(a.h)  # steps in through the door
			a.fade_t = 0.65
		&"fire":
			a.state = State.ACT
			var fc := _poi_xy(_fire)
			a.want_heading = (fc - a.xy).angle()
			crowd.play(a.h, a.clip, _dance_rate(a) if a.dancer else _rng.randf_range(0.92, 1.08))
		&"play":
			a.state = State.ACT
			crowd.play(a.h, &"idle", 1.2)
		&"deliver":
			a.state = State.ACT
			a.clip = &"idle"
			a.timer = _rng.randf_range(1.2, 2.5)
			a.on_arrive = &"delivered"
			crowd.play(a.h, &"idle", 1.0)
		_:
			a.state = State.ACT
			if a.goal_poi >= 0:
				var f := _poi_f(a.goal_poi)
				var p: Dictionary = _pois[a.goal_poi]
				if p.type in [Poi.SHRINE, Poi.WOODPILE]:
					f = (_poi_xy(a.goal_poi) - a.xy).normalized()
				a.want_heading = f.angle() + _rng.randf_range(-0.25, 0.25)
			elif a.face != Vector2.ZERO:
				a.want_heading = a.face.angle()
			a.face = Vector2.ZERO
			crowd.play(a.h, a.clip, _rng.randf_range(0.9, 1.1) * (0.85 if a.elder else 1.0))


func _act(a: Agent, dt: float) -> void:
	a.timer -= dt
	_turn(a, dt)
	if a.on_arrive == &"fire" and a.dancer:
		# the ring of dancers turns slowly around the fire
		a.ring_angle += DANCE_OMEGA * dt
		var fc := _poi_xy(_fire)
		a.xy = fc + Vector2.from_angle(a.ring_angle) * a.ring_r
		a.want_heading = (fc - a.xy).angle()
	if a.clip == &"idle" and a.state == State.ACT and a.on_arrive != &"delivered":
		a.glance -= dt
		if a.glance <= 0.0:
			a.want_heading += _rng.randf_range(-0.9, 0.9)
			a.glance = _rng.randf_range(3.0, 9.0)
	if a.timer > 0.0:
		return
	if a.on_arrive == &"play" and a.hops > 0 and a.activity == &"gather":
		_go_play(a, false)
		return
	if a.on_arrive == &"delivered":
		a.load = 0
		crowd.set_load(a.h, 0)
		_decide(a)
		return
	# work done: carry something back
	if a.goal_poi >= 0 and a.activity == &"work":
		var t: int = _pois[a.goal_poi].type
		var dest := -1
		var load := 0
		match t:
			Poi.FIELD:
				if _rng.randf() < 0.5:
					load = 1
					dest = a.home if _rng.randf() < 0.6 else _fire
			Poi.GROVE:
				load = 3
				dest = _first(Poi.WOODPILE)
			Poi.WATER:
				load = 2
				dest = a.home
			Poi.WOODPILE:
				if _rng.randf() < 0.5:
					load = 3
					dest = _fire
		if dest >= 0 and load > 0:
			_release(a)
			a.load = load
			crowd.set_load(a.h, load)
			var target := _poi_xy(dest)
			if dest == _fire:
				target += Vector2.from_angle(_rng.randf() * TAU) * 1.6
			else:
				target += _poi_f(dest) * 0.6 + Vector2.from_angle(_rng.randf() * TAU) * 0.5
			_travel(a, target, &"deliver", false)
			return
	_decide(a)


func _walk(a: Agent, dt: float) -> void:
	if a.fade_t > 0.0:
		a.fade_t -= dt
		if a.fade_t <= 0.0:
			crowd.set_flag(a.h, 4, false)
	if a.route_i >= a.route.size():
		_arrive(a)
		return
	var target := a.route[a.route_i]
	var to := target - a.xy
	var d := to.length()
	var last := a.route_i == a.route.size() - 1
	if d < (0.12 if last else 0.9):
		a.route_i += 1
		if a.route_i >= a.route.size():
			a.xy = target if last else a.xy
			_arrive(a)
		return
	var base := a.base_speed
	var v := base * a.speed * a.pace
	if last and d < 1.2:
		v *= lerpf(0.55, 1.0, d / 1.2)  # slow down to stop
	var dir := to / d
	# separation from nearby walkers and people standing about
	if (a.h + _frame) % 3 == 0:
		a.push = _separation(a)
	var mv := (dir * v + a.push).limit_length(v * 1.25)
	a.want_heading = mv.angle() if mv.length() > 0.05 else a.want_heading
	_turn(a, dt)
	# walk where we face (turns are arcs, never moonwalks)
	var fwd := Vector2.from_angle(a.heading)
	var step := maxf(mv.dot(fwd), v * 0.25) * dt
	a.xy += fwd * minf(step, d + 0.05)
	crowd.set_rate(a.h, maxf(step / dt, 0.05) / maxf(base, 0.05))


## Dancers step sideways round the fire: play the dance so its steps match the ring's speed (the
## clip travels to the dancer's right, which is the way the ring turns), and the feet stay planted.
func _dance_rate(a: Agent) -> float:
	var side := crowd.clip_side(a.variant, &"dance")
	if side <= 0.0:
		return _rng.randf_range(0.92, 1.08)
	return clampf(DANCE_OMEGA * a.ring_r / side, 0.6, 1.6)


func _play_walk(a: Agent) -> void:
	var clip := &"walk" if a.load == 0 else &"carry"
	a.base_speed = crowd.clip_speed(a.variant, clip)
	a.pace = 1.55 if a.on_arrive == &"play" else 1.0  # children at play skip and run
	crowd.play(a.h, clip, a.speed * a.pace)


func _turn(a: Agent, dt: float) -> void:
	if a.want_heading == a.heading:
		return
	var diff := wrapf(a.want_heading - a.heading, -PI, PI)
	if absf(diff) < 0.0005:
		a.heading = a.want_heading
		return
	a.heading += clampf(diff, -TURN_RATE * dt, TURN_RATE * dt)


# --- places and slots ------------------------------------------------------------------------------

func _read_village() -> void:
	var o: Vector3 = Vector3.ZERO
	var src: Array = village.get("pois")
	for p in src:
		o += (p.pos as Vector3).normalized()
	_center = o.normalized() if o.length() > 0.01 else Vector3.UP
	_e1 = _center.cross(Vector3.UP if absf(_center.y) < 0.95 else Vector3.RIGHT).normalized()
	_e2 = _center.cross(_e1)
	for p in src:
		var q: Dictionary = p.duplicate()
		q.xy = _to_plane(p.pos)
		var f: Vector3 = p.get("facing", Vector3.ZERO)
		q.f = Vector2(f.dot(_e1), f.dot(_e2)).normalized() if f.length() > 0.01 else Vector2.RIGHT
		q.used = {}  # slot -> agent
		var idx := _pois.size()
		_pois.append(q)
		if not _by_type.has(p.type):
			_by_type[p.type] = []
		_by_type[p.type].append(idx)
		if p.type == Poi.PATH:
			_paths.append(q.xy)
	_fire = _first(Poi.FIRE)
	# path graph: link each waypoint to its nearest neighbours
	for i in _paths.size():
		var near := []
		for j in _paths.size():
			if i != j:
				near.append([_paths[i].distance_to(_paths[j]), j])
		near.sort_custom(func(x, y): return x[0] < y[0])
		var links := PackedInt32Array()
		for k in mini(3, near.size()):
			if near[k][0] < 22.0:
				links.append(near[k][1])
		_path_links.append(links)
	for i in _path_links.size():
		for j in _path_links[i]:
			if not i in _path_links[j]:
				_path_links[j].append(i)


func _first(type: int) -> int:
	var l: Array = _by_type.get(type, [])
	return l[0] if not l.is_empty() else -1


func _poi_xy(i: int) -> Vector2:
	return _pois[i].xy


func _poi_f(i: int) -> Vector2:
	return _pois[i].f


func _free_pois(type: int) -> Array:
	return (_by_type.get(type, []) as Array).filter(func(i): return _pois[i].used.size() < _slot_cap(i))


## How many people a place takes: capacity is a hint; gathering places take extra rows.
func _slot_cap(pi: int) -> int:
	var p: Dictionary = _pois[pi]
	var cap := maxi(int(p.get("capacity", 1)), 1)
	match int(p.type):
		Poi.SHRINE:
			return maxi(cap * 2, 20)
		Poi.FIELD:
			return cap + 2
		_:
			return cap + 1


func _take_slot(pi: int, a: Agent) -> int:
	var used: Dictionary = _pois[pi].used
	var cap := _slot_cap(pi)
	var order := range(cap)
	order.shuffle()
	for s in order:
		if not used.has(s):
			used[s] = a
			return s
	return 0


func _release(a: Agent) -> void:
	if a.goal_poi >= 0 and a.goal_slot >= 0:
		var used: Dictionary = _pois[a.goal_poi].used
		if used.get(a.goal_slot) == a:
			used.erase(a.goal_slot)
	a.goal_slot = -1
	a.dancer = false
	a.ring_r = 0.0


## Where slot s of a POI is: spread so people never stand in each other.
func _slot_xy(pi: int, s: int) -> Vector2:
	var p: Dictionary = _pois[pi]
	var c: Vector2 = p.xy
	var f: Vector2 = p.f
	var side := Vector2(-f.y, f.x)
	match int(p.type):
		Poi.SHRINE:
			# kneeling in arcs before the shrine
			var row := s / 5
			var k := s % 5
			var r := 2.6 + row * 1.15
			var a := f.angle() + (k - 2) * (0.95 / r) * 1.25
			return c + Vector2.from_angle(a) * r
		Poi.WOODPILE:
			return c + Vector2.from_angle(f.angle() + (s - 1) * 1.1) * 1.7
		Poi.FIELD:
			return c + side * (s - 0.0) * 1.2 + f * _rng.randf_range(-0.3, 0.3)
		Poi.GROVE, Poi.WATER:
			return c + side * (s - 1) * 1.6 - f * 0.5
		_:
			return c + side * (s - 1) * 1.0


func _ring_count(r: float) -> int:
	var n := 0
	for a in _agents:
		if a.on_arrive == &"fire" and absf(a.ring_r - r) < 0.4:
			n += 1
	return n


func _count_dancers() -> int:
	var n := 0
	for a in _agents:
		if a.dancer:
			n += 1
	return n


## An angle on a ring around the fire with no one within `gap` meters.
func _free_angle(r: float, gap: float) -> float:
	var best := _rng.randf() * TAU
	var best_d := -1.0
	for i in 24:
		var ang := _rng.randf() * TAU
		var dmin := INF
		for a in _agents:
			if a.on_arrive == &"fire" and a.ring_r > 0.0 and absf(a.ring_r - r) < 0.6:
				dmin = minf(dmin, absf(wrapf(a.ring_angle - ang, -PI, PI)) * r)
		if dmin > gap:
			return ang
		if dmin > best_d:
			best_d = dmin
			best = ang
	return best


# --- routes ------------------------------------------------------------------------------------------

func _route(from: Vector2, to: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	if _paths.size() < 2 or from.distance_to(to) < PATH_MIN:
		out.append(to)
		return out
	var s := _nearest_path(from)
	var e := _nearest_path(to)
	if s == e:
		out.append(_paths[s])
		out.append(to)
		return out
	var key := Vector2i(s, e)
	var nodes: PackedInt32Array = _route_cache.get(key, PackedInt32Array())
	if nodes.is_empty():
		nodes = _dijkstra(s, e)
		_route_cache[key] = nodes
	# skip the first waypoint when it lies behind us
	var start := 0
	if nodes.size() > 1 and from.distance_to(_paths[nodes[1]]) < _paths[nodes[0]].distance_to(_paths[nodes[1]]):
		start = 1
	for k in range(start, nodes.size()):
		# a little sideways scatter keeps people from walking in single file
		out.append(_paths[nodes[k]] + Vector2(_rng.randf_range(-0.7, 0.7), _rng.randf_range(-0.7, 0.7)))
	if out.size() > 1 and to.distance_to(out[out.size() - 2]) < out[out.size() - 1].distance_to(out[out.size() - 2]):
		out.remove_at(out.size() - 1)
	out.append(to)
	return out


func _nearest_path(p: Vector2) -> int:
	var best := 0
	var bd := INF
	for i in _paths.size():
		var d := _paths[i].distance_squared_to(p)
		if d < bd:
			bd = d
			best = i
	return best


func _dijkstra(s: int, e: int) -> PackedInt32Array:
	var n := _paths.size()
	var dist := PackedFloat32Array()
	dist.resize(n)
	dist.fill(INF)
	var prev := PackedInt32Array()
	prev.resize(n)
	prev.fill(-1)
	var done := PackedByteArray()
	done.resize(n)
	dist[s] = 0.0
	for _i in n:
		var u := -1
		var bd := INF
		for k in n:
			if done[k] == 0 and dist[k] < bd:
				bd = dist[k]
				u = k
		if u < 0 or u == e:
			break
		done[u] = 1
		for v in _path_links[u]:
			var nd := dist[u] + _paths[u].distance_to(_paths[v])
			if nd < dist[v]:
				dist[v] = nd
				prev[v] = u
	var out := PackedInt32Array()
	var c := e
	while c >= 0:
		out.insert(0, c)
		c = prev[c]
	if out.is_empty() or out[0] != s:
		return PackedInt32Array([s, e])
	return out


# --- movement helpers ---------------------------------------------------------------------------------

func _cell(xy: Vector2) -> int:
	return (floori(xy.x / 1.5) + 4096) * 8192 + floori(xy.y / 1.5) + 4096


func _build_grid() -> void:
	_grid.clear()
	for i in _agents.size():
		var a := _agents[i]
		if a.state == State.INSIDE:
			continue
		var k := _cell(a.xy)
		var cell: PackedInt32Array = _grid.get(k, PackedInt32Array())
		cell.append(i)
		_grid[k] = cell


func _separation(a: Agent) -> Vector2:
	var push := Vector2.ZERO
	var k := _cell(a.xy)
	var sep := SEPARATION * (0.75 if a.child else 1.0)
	for dk in [-8193, -8192, -8191, -1, 0, 1, 8191, 8192, 8193]:
		var cell: PackedInt32Array = _grid.get(k + dk, PackedInt32Array())
		for j in cell:
			var b := _agents[j]
			if b == a:
				continue
			var d := a.xy - b.xy
			var l := d.length()
			var want := sep if b.state == State.WALK else sep + 0.25
			if l < want and l > 0.001:
				# walkers yield to people who are busy; between walkers, both step aside
				push += d / l * (want - l) * (2.5 if b.state != State.WALK else 1.6)
			elif l <= 0.001:
				push += Vector2.from_angle(a.heading + PI * 0.5) * 0.3
	return push


func _to_plane(p: Vector3) -> Vector2:
	var d := p.normalized()
	var k := d.dot(_center)
	var q := d / maxf(k, 0.2) - _center
	return Vector2(q.dot(_e1), q.dot(_e2)) * data.radius


func _plane_dir(xy: Vector2) -> Vector3:
	return (_center + (_e1 * xy.x + _e2 * xy.y) / data.radius).normalized()


func _height(xy: Vector2) -> float:
	var dir := _plane_dir(xy)
	# The village raises terraces and a plaza above the terrain: stand on those, not under them.
	if _village_ground:
		return maxf(village.call("ground_h", village.call("local_of", dir)), 0.0)
	return maxf(data.height_at(dir), 0.0)


func _xform(a: Agent) -> Transform3D:
	var dir := _plane_dir(a.xy)
	var up := dir
	var f3 := _e1 * cos(a.heading) + _e2 * sin(a.heading)
	f3 = (f3 - up * f3.dot(up)).normalized()
	return Transform3D(Basis(up.cross(f3), up, f3).scaled(Vector3.ONE * a.size), dir * (data.radius + a.ground - 0.02))
