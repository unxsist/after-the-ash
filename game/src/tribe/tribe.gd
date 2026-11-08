class_name Tribe
extends Node3D
## The living tribe (Milestones 3 and 6): villagers who follow TribeDefs.SCHEDULE through the day, walk
## between the village's places (Village.pois) and play the matching clip, drawn by a Crowd; and since
## Milestone 6 a population with real needs and real stakes (the plan of milestone 6, "People").
##
## Daily life: work at fields (farm), the woodpile (chop), the grove edge (chop), the water (fetch) and
## construction sites (build, carrying poles), carrying baskets to the granary, jars home and wood to the
## fire; prayer kneeling before the shrine or a prayer totem; gatherings at the fire (a ring of dancers
## circling it at dusk, the rest sitting around it); rest beside the hut by day and inside it at night.
##
## People: every villager has a Bloom name (BloomNames), an age in game days and a life stage
## (Population: toddler, child, adult, elder), a home (a HUT with room), and needs: water, food and
## shelter, from which comes a mood. The needs economy (TribeNeeds) runs on a slow tick in round-robin
## batches: wells follow the ground around them (life, moisture, rain), the fields' yield feeds the
## granary through the farmers, people drink and eat. With water, food and room to spare, children are
## born; when the homes fill up the tribe asks the village for a new one (Village.begin_site) and sends
## builders, and when food runs short, for a field. Neglect shows (slow, weary, a tired tint), the village
## pleads, and after two or three days of a hard unmet need the weakest lie down and fade (elders and the
## youngest first). At zero, a few wanderers walk in out of the ash to Liora. Never a game over.
##
## Agents live in the village's tangent plane (2D meters around the village centre, mapped onto the
## sphere), so steering, separation and slots are plain 2D. Decisions are event driven (when a task ends,
## or staggered after the schedule changes); the per-frame work is movement for walkers only, and ground
## heights are sampled a few agents per frame.
##
## API: setup(data, village, count), set_hour(h); step(dt) runs from _process unless `manual`.
## Dev (main.tscn): --people=N, --people-debug (prints the needs every few seconds), --people-thirst (dry
## wells and thirsty people from the start), --people-hungry (an empty granary).
## Milestone 6: summary(), react(kind, pos, radius), worshippers(), call_to_prayer(pos, duration),
## save_state() / load_state(d), people(); signals born, faded, needs_changed (and announced, for tests).
## M8 (Mission 2): spawn_newcomers(at, people) puts people waiting outside the village (an island across the
## water), walk_in(path) brings them over a given path (a root bridge) to the fire, where they join the tribe
## (newcomers_joined). While they wait they take no part in daily life and aren't saved (the mission makes them
## again on Continue).

const Poi := TribeDefs.Poi
const SEPARATION := 0.62  # m between walkers (children less)
const TURN_RATE := 4.0  # rad/s
const HEIGHT_EVERY := 6  # frames between ground samples per agent
const PATH_MIN := 9.0  # m: shorter trips walk straight
const FIRE_DANCE_R := 2.55  # (props wave 2: from 3.0, now round the fire itself, between the ring's stones and the benches)
const FIRE_SIT_R := [4.3, 5.2, 6.0]  # (props wave 2: from 4.6, 5.7, 6.8, now round the fire itself: behind the benches, on the plaza)
const DANCE_OMEGA := 0.11  # rad/s the dancing ring turns
## Who lives in the village at the start (variant, share). Variants the crowd lacks are skipped.
const VARIANT_MIX := [[&"woman", 0.17], [&"man", 0.18], [&"elder_woman", 0.07], [&"elder_man", 0.07],
	[&"girl", 0.1], [&"boy", 0.1], [&"keeper", 0.04], [&"gatherer", 0.1], [&"mother", 0.09], [&"toddler", 0.08]]
## M8 villagers: the people of the story live in the village, each with a look of their own (they don't grow up or
## pass of old age; thirst and hunger still count).
const NAMED_PEOPLE := {&"ilu": "Ilu", &"oru": "Oru", &"mimi": "Mimi", &"sela": "Sela"}

## Milestone 6 pacing (game days; a game day is 8 real minutes at speed 1).
const MAX_PEOPLE := 200
const DAY_SECONDS := 480.0  ## nominal game seconds per day (work_site amounts are in these)
const NEEDS_TICK := 0.5  ## real seconds between needs ticks
const NEEDS_BATCHES := 4  ## people are updated in this many round-robin batches
const BIRTH_RATE := 0.14  ## births per adult per game day when everything is plentiful
const FADE_GAP := 0.1  ## game days between two people fading (never all at once)
const WANDER_DELAY := 0.3  ## game days after the last one fades before wanderers come
const WARN_GAP := 0.4  ## game days before the same warning toast again
const PLEA_GAP := 0.15  ## game days between pleading barks
const BIG_PLEA_GAP := 1.2  ## game days between the Elder's / Keeper's pleas in the dialogue box
## The wells and the granary at the start of World 1 ("our fields are dry and the wells are low").
const START_WELLS := 0.55
const START_FOOD_DAYS := 4.0
## Look flag (COLOR.b, see villager.gdshader) for a tired tint on people in need. Villagers v3 renders it.
const WEARY_FLAG := 1024

## Emitted when setup() has spawned everyone (setup waits for Village.built if the village isn't ready).
signal populated
signal born(person: Dictionary)          ## {name, variant, home, pos}
signal faded(person: Dictionary)         ## {name, variant, age, cause: &"thirst"|&"hunger"|&"age", pos}
signal needs_changed(summary: Dictionary)  ## see summary()
## Every toast, plea and bark the tribe raises (text, kind: &"info"|&"warning"|&"success"|&"bark"|&"plea").
signal announced(text: String, kind: StringName)
## M8: the newcomers walked in (walk_in) and every one of them has reached the fire.
signal newcomers_joined

enum State { WALK, ACT, INSIDE }

var data: PlanetData
var village: Node
var crowd: Crowd
var hour := 12.0
var manual := false
## Seconds of simulated time so far (decisions, timers).
var clock := 0.0
## Game days lived so far (follows the hour, so it keeps pace with the day speed).
var day := 0.0
## The needs economy: wells, crop, granary.
var needs := TribeNeeds.new()
## Dev and tests: no toasts, barks or sounds.
var quiet := false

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
var _granary := -1
var _block := -1  # current SCHEDULE block
var _frame := 0
var _rng := RandomNumberGenerator.new()
var _grid := {}
var _stat := {}
var _village_ground := false
var _still_after := -1.0  # dev (--tribe-still=S): stop after S seconds, for crisp screenshots

# Milestone 6 state
var _hour_seen := -1.0
var _econ_day := 0.0
var _needs_timer := 0.0
var _rr := 0
var _names := {}  # living names (a set)
var _free_handles := {}  # variant -> Array[int] of hidden crowd handles to reuse
var _dead: Array[Agent] = []
var _synced := 0  # village POIs read so far
var _sync_timer := 0.0
var _sites: Array = []
var _sites_timer := 0.0
var _world_timer := 0.0
var _water_timer := 0.0
var _yield_timer := 0.0
var _retry := {&"home": 0.0, &"field": 0.0}
var _birth_acc := 0.0
var _birth_toast := -10.0
var _debug_t := -10.0
var _last_fade := -10.0
var _wanderers_at := -1.0
var _status := {&"water": &"ok", &"food": &"ok", &"people": &"ok"}
var _warned := {}  # warning key -> day
var _plea_day := -10.0
var _big_plea := {}  # need -> day
var _dry_days := 0.0  # how long water or food has been short (the first rain after it is a feast)
var _raining := false
var _prayer_until := -1.0
var _prayer_xy := Vector2.ZERO
var _prayer_n := 0
var _prayer_totem := false
var _liora_xy := Vector2(INF, INF)
var _summary := {}
var _summary_emit := 0.0
var _worship_cache: Array = []
var _worship_t := -1.0
var _hovered: Agent
var _hover_t := 0.0
var _pending_load := {}
var _today := {births = 0, losses = 0, day = 0}
var _newcomers: Array[Agent] = []  # M8: waiting outside the village or walking in (held)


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
	# Milestone 6: the person
	var name := ""
	var sex := &"f"
	var age := 20.0  # game days
	var lifespan := 40.0
	var stage := &"adult"
	var water := 0.8  # 0..1
	var food := 0.8  # 0..1
	var mood := 0.6  # 0..1
	var distress := 0.0  # game days of hard unmet need
	var frailty := 3.0  # days of hard need endured before fading
	var cause := &""
	var need_day := 0.0  # when the needs were last updated
	var weak := false  # thirsty or hungry: slow and weary
	var hard := false  # no water or no food at all
	var fading := false
	var fade_phase := 0
	var grow_pending := false
	var site := -1  # construction site id while building
	var pole := false  # carrying a pole to a site
	var running := false  # fleeing
	var wanderer := false  # walking in out of the ash
	var look := Color()
	var held := false  # M8: a newcomer waiting outside the village, or walking in along the mission's path


func _ready() -> void:
	_rng.seed = 1234
	_still_after = float(Shot.arg("tribe-still", "-1"))
	# Saved with the world (a load before setup() is kept and applied once the tribe is populated).
	var save := get_node_or_null(^"/root/SaveGame")
	if save and not manual:
		save.call("register", "tribe", self)


func _exit_tree() -> void:
	var save := get_node_or_null(^"/root/SaveGame")
	if save and save.has_method("unregister") and not manual:
		save.call("unregister", "tribe")


func setup(p_data: PlanetData, p_village: Node, count: int) -> void:
	data = p_data
	village = p_village
	if (village.get("pois") as Array).is_empty() and village.has_signal("built"):
		await village.built
	_village_ground = village.has_method("ground_h") and village.has_method("local_of")
	crowd = Crowd.new()
	crowd.name = "Crowd"
	add_child(crowd)
	# Room for the whole tribe at its largest in every look (hidden instances cost nothing).
	crowd.setup(maxi(64, MAX_PEOPLE / 2))
	_read_village()
	var mix: Array = []
	for m in VARIANT_MIX:
		if crowd.has_variant(m[0]):
			mix.append(m)
	var mix_total := 0.0
	for m in mix:
		mix_total += float(m[1])
	var named_n := NAMED_PEOPLE.size() if count >= 12 else 0  # M8 villagers: part of the head count
	if named_n > 0:
		_add_named_people()
	for i in mini(count - named_n, MAX_PEOPLE):
		var r := _rng.randf() * mix_total
		var v: StringName = &"woman"
		for m in mix:
			r -= m[1]
			if r <= 0.0:
				v = m[0]
				break
		var a := _new_agent(v, Population.start_age(v, _rng))
		a.water = _rng.randf_range(0.55, 0.95)
		a.food = _rng.randf_range(0.6, 1.0)
		a.mood = _rng.randf_range(0.5, 0.7)
	_assign_homes()
	for a in _agents:
		a.xy = _poi_xy(a.home) + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(1.0, 4.0) if a.home >= 0 else \
			(_poi_xy(_fire) if _fire >= 0 else Vector2.ZERO) + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(7.0, 10.0)
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
	# The stores at the start: the wells are low, a few days of food in the granary.
	for pi in _by_type.get(Poi.WATER, []):
		if not _pois[pi].get("open", false):
			needs.add_well(_poi_xy(pi), _plane_dir(_poi_xy(pi)), START_WELLS)
	needs.tally(_agents)
	needs.store = needs.consumption * START_FOOD_DAYS
	if Shot.args.has("people-thirst"):
		for s in needs.sources:
			s.level = 0.0
		for a in _agents:
			a.water = _rng.randf_range(0.0, 0.2)
	if Shot.args.has("people-hungry"):
		needs.store = 0.0
		for a in _agents:
			a.food = _rng.randf_range(0.0, 0.2)
	_econ_day = day
	for a in _agents:
		a.need_day = day
	_connect_village()
	_block = _block_of(hour)
	# start the day in progress: everyone already at (or on the way to) what the hour asks of them
	for a in _agents:
		_decide(a, true)
	_sample_world()
	_refresh_summary()
	if not _pending_load.is_empty():
		var d := _pending_load
		_pending_load = {}
		load_state(d)
	set_process(true)
	populated.emit()


## M8 villagers: adds the named villagers who aren't here yet (at a new game, or in a save from before them).
func _add_named_people() -> Array[Agent]:
	var added: Array[Agent] = []
	for v: StringName in NAMED_PEOPLE:
		if not crowd.has_variant(v):
			continue
		var there := false
		for a in _agents:
			there = there or a.variant == v
		if there:
			continue
		var a := _new_agent(v, Population.start_age(v, _rng))
		_names.erase(a.name)
		a.name = NAMED_PEOPLE[v]
		_names[a.name] = true
		a.water = _rng.randf_range(0.7, 0.95)
		a.food = _rng.randf_range(0.7, 1.0)
		a.mood = _rng.randf_range(0.6, 0.8)
		a.size = 1.0
		a.xy = (_poi_xy(_fire) if _fire >= 0 else Vector2.ZERO) + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(6.0, 9.0)
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		added.append(a)
	return added


## Dev (src/dev/hero_shots.gd): a named villager stands at `dir`, facing `toward`, until the run ends.
func pose_for_shot(variant: StringName, dir: Vector3, toward: Vector3) -> void:
	for a in _agents:
		if a.variant != variant and a.name != String(variant):
			continue
		a.xy = _to_plane(dir)
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		a.held = true
		a.state = State.ACT
		a.on_arrive = &"act"
		a.activity = &"wait"
		a.clip = &"idle"
		a.timer = 1e9
		var f := _to_plane(toward) - a.xy
		a.want_heading = f.angle()
		a.heading = a.want_heading
		crowd.play(a.h, a.clip, 1.0)
		crowd.set_xform(a.h, _xform(a))
		return


## M8 villagers: where a named villager is now (Vector3.INF if not in the village), for cutscenes and missions.
func named_transform(variant: StringName) -> Transform3D:
	for a in _agents:
		if a.variant == variant:
			return _xform(a)
	return Transform3D(Basis.IDENTITY, Vector3.INF)


## Milestone 6: the tribe at a glance, for the HUD and the mission:
## {people, children, elders, adults, homes_free, capacity, water (0..1, the wells' fill; 1 with open water
##  near), food (0..1, FULL_FOOD_DAYS of food in the granary = 1), food_days, yield and eats (rations per
##  game day), mood (0..1), thirsty, hungry, homeless, weak (in hard need), worshipping, births, losses
##  (since the start), building (homes and fields under construction), day}
func summary() -> Dictionary:
	if _summary.is_empty():
		_refresh_summary()
	return _summary


## The people, for missions and tests: [{name, called, variant, stage, age, water, food, mood, home, pos}].
func people() -> Array:
	var out := []
	for a in _agents:
		out.append({name = a.name, called = BloomNames.called(a.name, a.stage), variant = a.variant, stage = a.stage,
			age = a.age, water = a.water, food = a.food, mood = a.mood, home = a.home, pos = _world(a)})
	return out


## Milestone 6: the crowd reacts to something at pos (kind: &"miracle" cheer, &"watch" gather to see Liora
## cast, &"flee" run from lava or fire, &"rain" look up, and dance in the first rain after a drought).
func react(kind: StringName, pos: Vector3, radius := 30.0) -> void:
	if crowd == null:
		return
	var c := _to_plane(pos)
	match kind:
		&"miracle":
			_react_miracle(c, radius)
		&"watch":
			_react_watch(c, radius)
		&"flee":
			_react_flee(c, radius)
		&"rain":
			_react_rain(c, radius)


## Milestone 6: where devotion rises right now, for the mana motes: [{pos: Vector3, strength: float}].
## People praying (dawn, a shrine or a prayer totem, a call to prayer) and dancing at the fire; stronger
## when they are content and when Liora is near.
func worshippers() -> Array:
	if crowd == null:
		return []
	if clock - _worship_t < 0.25 and _worship_t >= 0.0:
		return _worship_cache
	_worship_t = clock
	var out := []
	var calling := clock < _prayer_until
	for a in _agents:
		if a.state != State.ACT or a.fading:
			continue
		var s := 0.0
		var totem := false
		if a.clip == &"pray" and (a.on_arrive == &"call" or (a.goal_poi >= 0 and int(_pois[a.goal_poi].type) in [Poi.SHRINE, Poi.TOTEM])):
			s = 1.0
			totem = a.on_arrive == &"call" and _prayer_totem or a.goal_poi >= 0 and int(_pois[a.goal_poi].type) == Poi.TOTEM
		elif a.dancer and a.on_arrive == &"fire":
			s = 0.7
		else:
			continue
		s *= 0.4 + a.mood
		s *= 1.0 + 0.8 * _liora_near(a.xy)
		if totem:
			s *= 1.4
		if calling:
			s *= 1.6
		if a.stage == &"toddler":
			s *= 0.3
		out.append({pos = _world(a) + _plane_dir(a.xy) * 1.5 * a.size, strength = s})
	_worship_cache = out
	return out


## Milestone 6: everyone drops their work and gathers to pray at the nearest shrine or prayer totem to
## pos, for `duration` seconds. No work gets done meanwhile.
func call_to_prayer(pos: Vector3, duration := 60.0) -> void:
	if crowd == null:
		return
	var p := _to_plane(pos)
	var best := -1
	var bd := INF
	for t in [Poi.SHRINE, Poi.TOTEM]:
		for pi in _by_type.get(t, []):
			if t == Poi.TOTEM and StringName(_pois[pi].get("kind", &"prayer")) != &"prayer":
				continue
			var d := _poi_xy(pi).distance_to(p)
			if d < bd:
				bd = d
				best = pi
	if best < 0:
		best = _fire
	_prayer_xy = _poi_xy(best) if best >= 0 else p
	_prayer_totem = best >= 0 and int(_pois[best].type) == Poi.TOTEM
	_prayer_until = clock + duration
	_prayer_n = 0
	for a in _agents:
		if a.fading or a.wanderer:
			continue
		_release(a)
		a.load = 0
		crowd.set_load(a.h, 0)
		_go_call(a, false)


func agent_count() -> int:
	return _agents.size()


func set_hour(h: float) -> void:
	h = fposmod(h, 24.0)
	if _hour_seen >= 0.0:
		# Game days follow the hour (so they keep pace with the day speed); big jumps (dev) don't count.
		var dh := fposmod(h - _hour_seen, 24.0)
		if dh < 3.0:
			day += dh / 24.0
	_hour_seen = h
	hour = h
	var b := _block_of(hour)
	if b != _block and _block >= 0:
		# the rhythm of the day changes: people finish up within a minute, not all at once
		for a in _agents:
			if a.state != State.WALK and not a.fading and a.on_arrive != &"call" and not a.held:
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
		if _frame % 5 == 0:
			_hover()


## Advances the tribe by dt seconds.
func step(dt: float) -> void:
	if crowd == null:
		return
	clock += dt
	_frame += 1
	if not _dead.is_empty():
		_remove_dead()
	_needs_timer += dt
	if _needs_timer >= NEEDS_TICK:
		_needs_timer = 0.0
		_needs_tick()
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
						a.xy = _poi_xy(a.home) if a.home >= 0 else a.xy
				if a.grow_pending and a.fade_t <= 0.0:
					_grow(a)  # unseen: children grow up indoors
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


# --- people: birth, growing up, fading ------------------------------------------------------------------

func _new_agent(v: StringName, age: float) -> Agent:
	var a := Agent.new()
	a.variant = v
	a.age = age
	a.stage = Population.stage_of_variant(v)
	a.sex = Population.sex_of(v, _rng)
	a.lifespan = Population.lifespan(age, _rng)
	a.frailty = Population.frailty(a.stage, _rng)
	a.name = BloomNames.make(_rng, a.sex, _names)
	_names[a.name] = true
	a.speed = _rng.randf_range(0.9, 1.12)
	a.size = _rng.randf_range(0.94, 1.06)
	a.h = _spawn_handle(v)
	a.look = Crowd.random_look(v, _rng)
	crowd.set_look(a.h, a.look)
	a.night_owl = _rng.randf() < 0.04 and a.stage == &"adult"
	_apply_stage(a)
	a.heading = _rng.randf() * TAU
	a.want_heading = a.heading
	a.glance = _rng.randf_range(2.0, 9.0)
	a.need_day = day
	_agents.append(a)
	return a


func _apply_stage(a: Agent) -> void:
	a.elder = a.stage == &"elder"
	a.child = a.stage == &"child" or a.stage == &"toddler"
	a.toddler = a.stage == &"toddler"
	a.prefs = _work_prefs(a)


func _spawn_handle(v: StringName) -> int:
	var free: Array = _free_handles.get(v, [])
	if not free.is_empty():
		var h: int = free.pop_back()
		crowd.set_flag(h, 2, false)
		crowd.set_flag(h, 4, false)
		crowd.set_flag(h, WEARY_FLAG, false)
		crowd.set_load(h, 0)
		return h
	return crowd.spawn(v)


func _free_handle(h: int, v: StringName) -> void:
	crowd.set_shown(h, false)
	if not _free_handles.has(v):
		_free_handles[v] = []
	_free_handles[v].append(h)


## A child is born into a home with room, to a mother of the tribe.
func _birth() -> Agent:
	var room := _home_room()
	var mothers: Array = _agents.filter(func(m: Agent) -> bool: return m.sex == &"f" and m.stage == &"adult" and not m.fading)
	if mothers.is_empty() or room.is_empty():
		return null
	# a mother whose home has room, if any
	var mother: Agent = mothers[_rng.randi() % mothers.size()]
	for m: Agent in mothers:
		if room.has(m.home):
			mother = m
			break
	var sex := &"f" if _rng.randf() < 0.5 else &"m"
	var v := Population.variant_for(&"toddler", sex, &"", _rng, crowd.has_variant)
	var a := _new_agent(v, 0.0)
	a.sex = sex
	a.name = _rename(a)
	a.water = 1.0
	a.food = 1.0
	a.mood = 0.8
	a.home = mother.home if room.has(mother.home) else room.keys()[0]
	if mother.state == State.INSIDE:
		a.xy = _poi_xy(a.home) if a.home >= 0 else mother.xy
		a.state = State.INSIDE
		a.timer = maxf(mother.timer, 1.0)
		crowd.set_shown(a.h, false)
	else:
		a.xy = mother.xy + Vector2.from_angle(_rng.randf() * TAU) * 0.8
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		a.state = State.ACT
		a.on_arrive = &""
		a.clip = &"idle"
		a.timer = _rng.randf_range(4.0, 9.0)
		crowd.set_xform(a.h, _xform(a))
		crowd.appear(a.h, &"idle")
		a.fade_t = 0.65
	needs.births += 1
	_today.births += 1
	needs.spirit = minf(needs.spirit + 0.05, 1.0)
	needs.tally(_agents)
	var pos := _world(a)
	born.emit({name = a.name, variant = a.variant, home = a.home, pos = pos})
	# a big tribe has children often: a toast at most every 0.08 day (the HUD's +1 shows every birth)
	if day - _birth_toast > 0.08:
		_birth_toast = day
		_announce("A child is born: {name}", &"success", "people.born", a.name)
	if not quiet and not _silent():
		Sfx.play(&"sprout", pos, -4.0)
		if _rng.randf() < 0.5 and mother.state != State.INSIDE:
			_bark(mother, "bark.born", ["Welcome, little one.", "Look, Liora! Such tiny hands!",
				"Another little light for the Bloom."])
	return a


## The name a newborn got may lean the wrong way once its sex is drawn: draw again.
func _rename(a: Agent) -> String:
	_names.erase(a.name)
	var n := BloomNames.make(_rng, a.sex, _names)
	_names[n] = true
	return n


## Grows a person into the look of their stage (a new crowd instance; the old one is reused later).
func _grow(a: Agent) -> void:
	a.grow_pending = false
	var old_stage := a.stage
	a.stage = Population.stage_of(a.age)
	var v := Population.variant_for(a.stage, a.sex, a.variant, _rng, crowd.has_variant)
	if v != a.variant:
		var shown := crowd.is_shown(a.h)
		_free_handle(a.h, a.variant)
		a.variant = v
		a.h = _spawn_handle(v)
		a.look = Crowd.random_look(v, _rng)
		crowd.set_look(a.h, a.look)
		crowd.set_shown(a.h, shown)
		crowd.set_xform(a.h, _xform(a))
		crowd.set_flag(a.h, WEARY_FLAG, a.weak)
		crowd.play(a.h, a.clip if a.state != State.WALK else &"walk")
		if a.state == State.WALK:
			_play_walk(a)
	if old_stage != a.stage:
		a.frailty = Population.frailty(a.stage, _rng)
		a.night_owl = a.night_owl and a.stage == &"adult"
	_apply_stage(a)


## Someone lies down, glows and returns to the earth (cause: &"thirst", &"hunger" or &"age").
func _begin_fade(a: Agent, cause: StringName) -> void:
	if a.fading:
		return
	a.fading = true
	a.cause = cause
	_last_fade = day
	_release(a)
	a.route = PackedVector2Array()
	a.load = 0
	crowd.set_load(a.h, 0)
	if a.state == State.INSIDE:
		# out of the door, to lie in the doorway's light
		a.xy = _poi_xy(a.home) + _poi_f(a.home) * 1.2 if a.home >= 0 else a.xy
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		crowd.appear(a.h, &"lie")
		a.fade_t = 0.65
	a.state = State.ACT
	a.on_arrive = &"fade"
	a.fade_phase = 0
	a.clip = &"lie"
	a.dancer = false
	a.timer = _rng.randf_range(5.0, 8.0) if cause != &"age" else _rng.randf_range(8.0, 12.0)
	a.dirty = true
	crowd.play(a.h, &"lie", 1.0)


func _fade_step(a: Agent) -> void:
	if a.fade_phase == 0:
		a.fade_phase = 1
		a.timer = _crowd_fade(a.h)
		return
	if not a in _dead:
		_dead.append(a)


## The crowd's per-person fade (villagers v3: a dissolve into petals and light); the hut dissolve until then.
func _crowd_fade(h: int) -> float:
	for m in [&"fade_away", &"fade_out", &"dissolve"]:
		if crowd.has_method(m):
			var t: Variant = crowd.call(m, h)
			return float(t) if t is float and float(t) > 0.0 else 2.5
	crowd.vanish(h, &"lie")
	return 0.7


func _remove_dead() -> void:
	for a in _dead:
		var i := _agents.find(a)
		if i < 0:
			continue
		var pos := _world(a)
		_release(a)
		_free_handle(a.h, a.variant)
		_agents.remove_at(i)
		_names.erase(a.name)
		needs.losses += 1
		_today.losses += 1
		needs.spirit = maxf(needs.spirit - 0.12, 0.0)
		if _hovered == a:
			_hovered = null
		faded.emit({name = a.name, variant = a.variant, age = a.age, cause = a.cause, pos = pos})
		_announce("{name} has returned to the earth", &"info", "people.faded", BloomNames.called(a.name, a.stage))
		if not quiet and not _silent():
			Sfx.play(&"ui_hover", pos, -2.0)
	_dead.clear()
	_grid.clear()
	needs.tally(_agents)
	_assign_homes()
	if _agents.is_empty() and _wanderers_at < 0.0:
		_wanderers_at = day + WANDER_DELAY


## At zero, a handful of wanderers walk in out of the ash toward Liora.
func _wanderers() -> void:
	_wanderers_at = -1.0
	var goal := _liora_xy if _liora_xy.x != INF else (_poi_xy(_fire) if _fire >= 0 else Vector2.ZERO)
	var from_ang := _rng.randf() * TAU
	var n := _rng.randi_range(4, 6)
	var looks := [&"woman", &"man", &"gatherer", &"man", &"woman", &"girl"]
	var returning := _add_named_people()  # M8 villagers: the people of the story come back with them
	for i in n + returning.size():
		var v: StringName = looks[i % looks.size()]
		if not crowd.has_variant(v):
			v = &"woman"
		var a: Agent = returning[i - n] if i >= n else _new_agent(v, Population.start_age(v, _rng))
		a.water = 0.7
		a.food = 0.65
		a.mood = 0.45
		a.wanderer = true
		a.xy = goal + Vector2.from_angle(from_ang + _rng.randf_range(-0.25, 0.25)) * _rng.randf_range(55.0, 68.0)
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		a.activity = &"wander"
		a.clip = &"idle"
		a.timer = _rng.randf_range(6.0, 14.0)
		var spot := goal + Vector2.from_angle(from_ang + _rng.randf_range(-0.9, 0.9)) * _rng.randf_range(3.5, 6.0)
		a.face = (goal - spot).normalized()
		_travel(a, spot, &"act", false)
		a.pace = _rng.randf_range(0.7, 0.85)  # weary from the road
		crowd.appear(a.h, &"walk", a.speed * a.pace)
		a.fade_t = 0.65
	needs.store += 3.0 * n  # what they carried with them
	needs.tally(_agents)
	_assign_homes()
	_announce("Wanderers come out of the ash", &"info", "people.wanderers")
	if not quiet and not _silent():
		_say(&"echo", "people.wanderers.echo", "Look, little flame. Out of the ash, a few have found their way to you. Keep them well.")


# --- M8: newcomers (Mission 2) ---------------------------------------------------------------------------

## People waiting at `at` (a direction; an island across the water): [{variant, name, age (game days), layer
## (a colour layer of the variant's model, optional: Crowd.TIDE_LAYER dresses a child in the Tide's indigo)}]. They
## stand and sit about there until walk_in().
func spawn_newcomers(at: Vector3, people: Array) -> void:
	if crowd == null:
		return
	var c := _to_plane(at)
	for i in people.size():
		var p: Dictionary = people[i]
		var v := StringName(p.get("variant", "woman"))
		if not crowd.has_variant(v):
			v = &"woman" if Population.stage_of_variant(v) == &"adult" else (&"girl" if crowd.has_variant(&"girl") else &"woman")
		var a := _new_agent(v, float(p.get("age", Population.start_age(v, _rng))))
		if p.has("name"):
			_names.erase(a.name)
			a.name = String(p.name)
			_names[a.name] = true
		if p.has("layer"):
			a.look.r = float(p.layer)
			crowd.set_look(a.h, a.look)
		a.water = 0.55
		a.food = 0.5
		a.mood = 0.4
		a.held = true
		a.wanderer = true  # no reactions, no prayers until they arrive
		a.xy = c + Vector2.from_angle(i * TAU / maxf(people.size(), 1) + 0.4) * (1.2 if i > 0 else 0.0)
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		a.state = State.ACT
		a.on_arrive = &"act"
		a.activity = &"wait"
		a.clip = &"sit" if a.child else &"idle"
		a.timer = 1e9
		a.want_heading = _rng.randf() * TAU
		a.heading = a.want_heading
		crowd.set_shown(a.h, true)
		crowd.play(a.h, a.clip, _rng.randf_range(0.9, 1.1))
		crowd.set_xform(a.h, _xform(a))
		_newcomers.append(a)
	needs.tally(_agents)


## Brings the newcomers in: along `path` (directions: over the bridge), then by the village's paths to the fire,
## where they join daily life (newcomers_joined once the last arrives).
func walk_in(path: Array) -> void:
	if crowd == null or _newcomers.is_empty():
		return
	var fire := _poi_xy(_fire) if _fire >= 0 else Vector2.ZERO
	for i in _newcomers.size():
		var a := _newcomers[i]
		if not a.held:
			continue
		var route := PackedVector2Array()
		var jitter := Vector2(_rng.randf_range(-0.5, 0.5), _rng.randf_range(-0.5, 0.5))
		for d: Vector3 in path:
			route.append(_to_plane(d) + jitter)
		var from := route[route.size() - 1] if not route.is_empty() else a.xy
		var spot := fire + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(4.5, 6.5)
		route.append_array(_route(from, spot))
		a.route = route
		a.route_i = 0
		a.state = State.WALK
		a.on_arrive = &"joined"
		a.clip = &"idle"
		a.timer = _rng.randf_range(6.0, 12.0)
		a.face = (fire - spot).normalized()
		a.pace = 1.9  # (M8 integration: at their weary 0.85, the walk over the bridge took four minutes, past the step's limit)
		a.goal_poi = -1
		_play_walk(a)
	_assign_homes()


## Where the first newcomer (Nahla) is, on the ground (ZERO before any).
func newcomer_pos(i := 0) -> Vector3:
	if i >= _newcomers.size():
		return Vector3.ZERO
	return _world(_newcomers[i])


## True when every newcomer has reached the fire (or there are none).
func newcomers_arrived() -> bool:
	return _newcomers.all(func(n: Agent) -> bool: return not n.held)


func newcomer_count() -> int:
	return _newcomers.size()


## Takes the newcomers away again (the mission leaves before they walked in).
func remove_newcomers() -> void:
	for a in _newcomers:
		if a.held and _agents.has(a):
			_release(a)
			_free_handle(a.h, a.variant)
			_names.erase(a.name)
			_agents.erase(a)
	_newcomers = _newcomers.filter(func(n: Agent) -> bool: return not n.held)
	_grid.clear()
	needs.tally(_agents)


# --- the needs tick -------------------------------------------------------------------------------------

func _needs_tick() -> void:
	var dd := day - _econ_day
	_econ_day = day
	if _frozen():
		# the title screen: the world turns, but nobody starves while the player looks at it
		for a in _agents:
			a.need_day = day
		return
	_liora_update()
	_world_timer -= NEEDS_TICK
	if _world_timer <= 0.0:
		_world_timer = 3.0
		_sample_world()
	_sync_timer -= NEEDS_TICK
	if _sync_timer <= 0.0:
		_sync_timer = 2.0
		if (village.get("pois") as Array).size() != _synced:
			_sync_village()
	if int(day) != int(_today.day):
		_today = {births = 0, losses = 0, day = int(day)}
	# the stores: wells refill, the crop grows, farmers bring it in
	var farmers := 0
	var builders := {}
	for a in _agents:
		if a.state != State.ACT or a.fading:
			continue
		if a.on_arrive == &"act" and a.goal_poi >= 0 and int(_pois[a.goal_poi].type) == Poi.FIELD and a.activity == &"work":
			farmers += 1
		elif a.on_arrive == &"build" and a.site >= 0:
			builders[a.site] = builders.get(a.site, 0) + 1
	needs.advance(dd, farmers)
	if dd > 0.0 and village.has_method("work_site"):
		for id in builders:
			village.call("work_site", id, builders[id] * dd * DAY_SECONDS)
	# people, a batch at a time
	if not _agents.is_empty():
		var batch := ceili(_agents.size() / float(NEEDS_BATCHES))
		for k in batch:
			_rr = (_rr + 1) % _agents.size()
			_update_person(_agents[_rr])
	_life_events(dd)
	_plan_building()
	_warnings(dd)
	if _wanderers_at >= 0.0 and day >= _wanderers_at:
		_wanderers()
	_refresh_summary()
	if clock - _summary_emit >= 1.0:
		_summary_emit = clock
		needs_changed.emit(_summary)
		if Shot.args.has("people-debug") and clock - _debug_t >= 5.0:
			_debug_t = clock
			_debug_print()


func _update_person(a: Agent) -> void:
	if a.fading:
		return
	var dd := day - a.need_day
	a.need_day = day
	a.age += dd
	a.hard = needs.update_person(a, dd, a.home >= 0)
	var weak := a.water < TribeNeeds.NEED_LOW or a.food < TribeNeeds.NEED_LOW
	if weak != a.weak:
		a.weak = weak
		crowd.set_flag(a.h, WEARY_FLAG, weak)
		if a.state == State.WALK:
			_play_walk(a)
	if Population.stage_of(a.age) != a.stage and not a.grow_pending and not NAMED_PEOPLE.has(a.variant):  # M8 villagers
		a.grow_pending = true


func _life_events(dd: float) -> void:
	# Children grow up between activities; elders pass of old age, rarely and gently; the weakest fade
	# after days of hard need, one at a time.
	var worst: Agent = null
	var worst_r := 1.0
	var others := false  # M8 villagers: the people of the story fade last, the mission still needs them
	for a in _agents:
		others = others or (not a.fading and not NAMED_PEOPLE.has(a.variant))
	for a in _agents:
		if a.fading:
			continue
		# The Shrine Keeper speaks in the story: she doesn't pass of old age (thirst and hunger still count).
		if a.stage == &"elder" and a.age >= a.lifespan and a.variant != &"keeper" and not NAMED_PEOPLE.has(a.variant) and day - _last_fade > FADE_GAP:  # M8 villagers
			_begin_fade(a, &"age")
			continue
		var r := a.distress / maxf(a.frailty, 0.1)
		if r >= worst_r and (not others or not NAMED_PEOPLE.has(a.variant)):
			worst_r = r
			worst = a
	if worst and day - _last_fade > FADE_GAP:
		_begin_fade(worst, worst.cause if worst.cause != &"" else &"thirst")
	# Births: plenty of water and food, room in a home, a content tribe.
	if dd <= 0.0 or _agents.size() >= MAX_PEOPLE:
		return
	var s := _summary
	if s.is_empty():
		return
	var plenty: bool = (needs.has_open_water() or needs.water_fraction() >= 0.4) and int(s.thirsty) == 0 \
		and needs.food_days() >= 1.5 and (needs.yield_per_day >= needs.consumption * 0.9 or needs.food_days() >= 4.0) \
		and int(s.hungry) == 0 and float(s.mood) >= 0.55
	if not plenty or _home_room().is_empty():
		_birth_acc = minf(_birth_acc, 0.5)
		return
	var adults := 0
	for a in _agents:
		if a.stage == &"adult" and not a.fading:
			adults += 1
	_birth_acc += dd * BIRTH_RATE * adults * lerpf(0.6, 1.2, smoothstep(0.55, 0.9, float(s.mood)))
	if _birth_acc >= 1.0:
		_birth_acc -= _rng.randf_range(0.8, 1.2)
		_birth()


## Asks the village for a new home when the homes are full and life is good, and for a field when food
## runs short; sends builders (see _go_work).
func _plan_building() -> void:
	_sites_timer -= NEEDS_TICK
	if _sites_timer <= 0.0:
		_sites_timer = 3.0
		_sites = village.call("sites") if village.has_method("sites") else []
	if not village.has_method("begin_site") or _agents.size() < 4:
		return
	var s := _summary
	if s.is_empty():
		return
	var home_sites := 0
	var field_sites := 0
	for st: Dictionary in _sites:
		if StringName(st.get("kind", &"home")) == &"field":
			field_sites += 1
		else:
			home_sites += 1
	var content: bool = int(s.thirsty) == 0 and int(s.hungry) == 0 and float(s.mood) >= 0.6 \
		and (needs.has_open_water() or needs.water_fraction() >= 0.6) and needs.food_days() >= 1.5
	if int(s.homes_free) <= 1 and content and home_sites < 1 + _agents.size() / 30 and day >= _retry[&"home"] \
			and _agents.size() < MAX_PEOPLE:
		var id := int(village.call("begin_site", &"home", Vector3.ZERO))
		_retry[&"home"] = day + (0.25 if id < 0 else 0.05)
		if id >= 0:
			_sites = village.call("sites")
			_announce("The people begin a new home", &"info", "people.build.home")
	var short := needs.food_days() < 3.0 and needs.yield_per_day < needs.consumption * 1.1
	if short and field_sites == 0 and _agents.size() >= 8 and day >= _retry[&"field"]:
		var id := int(village.call("begin_site", &"field", Vector3.ZERO))
		_retry[&"field"] = day + (0.3 if id < 0 else 0.1)
		if id >= 0:
			_sites = village.call("sites")
			_announce("The people lay out a new field", &"info", "people.build.field")


## Warning toasts on the way down, pleading barks while it hurts, the Elder's plea for rain.
func _warnings(dd: float) -> void:
	if _agents.is_empty():
		return
	var s := _summary
	var open := needs.has_open_water()
	var wf := needs.water_fraction()
	# (a little hysteresis, so a well hovering at a threshold doesn't toast every minute)
	var was_w: StringName = _status[&"water"]
	var w := &"ok"
	if not open and wf < (0.08 if was_w == &"dry" else 0.04):
		w = &"dry"
	elif not open and wf < (0.35 if was_w != &"ok" else 0.25):
		w = &"low"
	var was_f: StringName = _status[&"food"]
	var f := &"ok"
	if needs.store < needs.consumption * (0.4 if was_f == &"empty" else 0.25):
		f = &"empty"
	elif needs.food_days() < (2.2 if was_f != &"ok" else 1.5) and needs.yield_per_day < needs.consumption * (1.1 if was_f != &"ok" else 1.0):
		f = &"low"
	var p := &"weak" if int(s.get("weak", 0)) > 0 else &"ok"
	if w != &"ok" or f == &"empty" or int(s.thirsty) + int(s.hungry) > 0:
		_dry_days += dd
	elif _dry_days > 0.0:
		_dry_days = maxf(_dry_days - dd * 0.25, 0.0)
	_transition(&"water", w, {&"low": ["The wells are running low", "people.warn.wells_low"],
		&"dry": ["The wells are dry", "people.warn.wells_dry"]}, ["The wells are full again", "people.ok.wells"])
	_transition(&"food", f, {&"low": ["The granary is running low", "people.warn.food_low"],
		&"empty": ["The granary is empty", "people.warn.food_empty"]}, ["The granary fills again", "people.ok.food"])
	_transition(&"people", p, {&"weak": ["Your people are weakening", "people.warn.weak"]}, [])
	# Pleas: a weak villager calls out to Liora now and then; the Elder (water) or the Keeper (food) asks
	# her in earnest once in a while.
	var thirst := w == &"dry" or int(s.thirsty) > 0
	var hunger := f == &"empty" or int(s.hungry) > 0
	if (thirst or hunger) and day - _plea_day > PLEA_GAP:
		var pick := _someone(func(a: Agent) -> bool: return a.weak and a.state != State.INSIDE and not a.fading)
		if pick == null:
			pick = _someone(func(a: Agent) -> bool: return a.state != State.INSIDE and not a.fading and not a.toddler)
		if pick:
			_plea_day = day
			if thirst and (not hunger or _rng.randf() < 0.6):
				_bark(pick, "bark.thirst", ["Liora, the wells are dry.", "Water... is there no water?",
					"The little ones are so thirsty, Liora.", "Only dust in the bucket again."])
			else:
				_bark(pick, "bark.hunger", ["The baskets are empty, Liora.", "Nothing left in the granary.",
					"The fields give us nothing.", "Even the elders go hungry now."])
	if thirst and day - float(_big_plea.get(&"water", -10.0)) > BIG_PLEA_GAP and int(s.thirsty) > 0:
		_big_plea[&"water"] = day
		_say(&"elder", "people.plea.water", "Liora! The wells give only dust. Call the rain, before the little ones weaken.")
	elif hunger and day - float(_big_plea.get(&"food", -10.0)) > BIG_PLEA_GAP and int(s.hungry) > 0:
		_big_plea[&"food"] = day
		_say(&"keeper", "people.plea.food", "The granary is bare, Liora. The fields need rain and seed, or we will go hungry.")


func _transition(key: StringName, now: StringName, worse: Dictionary, recovered: Array) -> void:
	var was: StringName = _status[key]
	if now == was:
		return
	_status[key] = now
	if worse.has(now):
		var order := worse.keys()
		var getting_worse := was == &"ok" or order.find(now) > order.find(was)
		if getting_worse and day - float(_warned.get(String(key) + String(now), -10.0)) > WARN_GAP:
			_warned[String(key) + String(now)] = day
			_announce(worse[now][0], &"warning", worse[now][1])
	elif now == &"ok" and not recovered.is_empty() and was != &"low":
		_announce(recovered[0], &"success", recovered[1])


# --- the world ------------------------------------------------------------------------------------------

## Samples what the needs depend on: the ground around the wells, open water near the village, the fields'
## yield, rain over the village, Liora.
func _sample_world() -> void:
	if data == null or not data.is_ready():
		return
	needs.sample_wells(data, data.radius)
	_water_timer -= 3.0
	if _water_timer <= 0.0:
		_water_timer = 15.0
		_find_open_water()
	needs.yield_per_day = _field_yield()
	needs.tally(_agents)
	# A shower over the village: people look up (and dance after a drought).
	var w: Object = get_parent().get("weather") if get_parent() else null
	if w and w.has_method("rain_at"):
		var r := float(w.call("rain_at", _center))
		if r > 0.35 and not _raining:
			_raining = true
			react(&"rain", _world_xy(Vector2.ZERO), 80.0)
		elif r < 0.1:
			_raining = false


func _debug_print() -> void:
	var s := _summary
	var wells := []
	for w in needs.sources:
		wells.append("%s %.0f/%.0f aq %.2f wet %.2f" % ["open" if w.open else "well", w.level, w.cap, w.aquifer, w.wet])
	var vy := float(village.call("field_yield")) if village.has_method("field_yield") else -1.0
	print("people: day %.2f h %.1f | %d (%d ch, %d el) homes %d free %d | water %.2f food %.1f d (crop %.1f) yield %.1f (village %.1f, %d field spots) eats %.1f | mood %.2f thirsty %d hungry %d weak %d | sites %d | %s | %s" % [
		day, hour, s.people, s.children, s.elders, s.capacity, s.homes_free, s.water, s.food_days, needs.crop, s.yield, vy,
		(_by_type.get(Poi.FIELD, []) as Array).size(), s.eats, s.mood, s.thirsty, s.hungry, s.weak, s.building,
		", ".join(wells), stats()])


func _field_yield() -> float:
	var y := float(village.call("field_yield")) if village.has_method("field_yield") else 0.0
	if y > 0.0:
		return y
	# Village.field_yield() gives nothing (a stub, or a village without fields): an estimate from the
	# life and moisture under the field spots (dead fields give nothing here either).
	var dirs := []
	for pi in _by_type.get(Poi.FIELD, []):
		dirs.append(_plane_dir(_poi_xy(pi)))
	return TribeNeeds.estimate_yield(data, dirs)


## Rivers, lakes and springs within reach of the village: drinkable while they flow. They become WATER
## places people fetch from.
func _find_open_water() -> void:
	var found := []
	for ring: float in [18.0, 32.0, 46.0, 60.0, 74.0]:
		var n := int(ring / 4.0)
		for k in n:
			var xy := Vector2.from_angle(TAU * k / n + ring) * ring
			var d := _plane_dir(xy)
			if data.height_at(d) > 0.4 and data.surface2_at(d).g > 0.5:
				found.append(xy)
		if found.size() >= 3:
			break
	var spots := []
	for xy: Vector2 in found:
		var near := false
		for sp: Dictionary in spots:
			if (sp.xy as Vector2).distance_to(xy) < 15.0:
				near = true
		if not near and spots.size() < 2:
			spots.append({xy = xy, dir = _plane_dir(xy)})
	needs.set_open_water(spots)
	# WATER places for them (old ones that dried up are dropped from the list people choose from)
	var waters: Array = _by_type.get(Poi.WATER, [])
	for pi in waters.duplicate():
		if _pois[pi].get("open", false):
			var keep := false
			for sp: Dictionary in spots:
				keep = keep or (sp.xy as Vector2).distance_to(_poi_xy(pi)) < 8.0
			if not keep:
				waters.erase(pi)
	for sp: Dictionary in spots:
		var have := false
		for pi in waters:
			have = have or (_pois[pi].get("open", false) and (sp.xy as Vector2).distance_to(_poi_xy(pi)) < 8.0)
		if not have:
			_add_place(Poi.WATER, sp.xy, -(sp.xy as Vector2).normalized(), 3, {open = true})


func _liora_update() -> void:
	var p := get_parent()
	var h: Node3D = p.get("heroine") if p else null
	_liora_xy = _to_plane(h.global_position) if h and h.is_inside_tree() else Vector2(INF, INF)


func _liora_near(xy: Vector2) -> float:
	if _liora_xy.x == INF:
		return 0.0
	return 1.0 - smoothstep(8.0, 25.0, xy.distance_to(_liora_xy))


func _frozen() -> bool:
	var p := get_parent()
	return p != null and p.get("title_mode") == true


func _silent() -> bool:
	return _frozen() or manual


func _refresh_summary() -> void:
	var s := {people = _agents.size(), children = 0, elders = 0, adults = 0, thirsty = 0, hungry = 0, homeless = 0,
		weak = 0, worshipping = 0}
	var mood := 0.0
	for a in _agents:
		match a.stage:
			&"toddler", &"child":
				s.children += 1
			&"elder":
				s.elders += 1
			_:
				s.adults += 1
		if a.water < TribeNeeds.NEED_LOW:
			s.thirsty += 1
		if a.food < TribeNeeds.NEED_LOW:
			s.hungry += 1
		if a.home < 0:
			s.homeless += 1
		if a.hard:
			s.weak += 1
		if a.state == State.ACT and (a.clip == &"pray" or (a.dancer and a.on_arrive == &"fire")):
			s.worshipping += 1
		mood += a.mood
	var cap := _capacity()
	s.capacity = cap
	s.homes_free = maxi(cap - (_agents.size() - int(s.homeless)), 0)
	s.water = needs.water_fraction()
	s.open_water = needs.has_open_water()
	s.food = needs.food_fraction()
	s.food_days = needs.food_days()
	s.yield = needs.yield_per_day
	s.eats = needs.consumption
	s.mood = mood / _agents.size() if not _agents.is_empty() else 0.0
	s.births = needs.births
	s.losses = needs.losses
	s.births_today = _today.births
	s.losses_today = _today.losses
	s.building = _sites.size()
	s.day = day
	_summary = s


# --- homes ----------------------------------------------------------------------------------------------

func _hut_cap(pi: int) -> int:
	return maxi(int(_pois[pi].get("capacity", 4)), 1)


func _capacity() -> int:
	var n := 0
	for pi in _by_type.get(Poi.HUT, []):
		n += _hut_cap(pi)
	return n


## Homes with room: {hut poi: free places}.
func _home_room() -> Dictionary:
	var used := {}
	for a in _agents:
		if a.home >= 0 and not a.fading:
			used[a.home] = used.get(a.home, 0) + 1
	var room := {}
	for pi in _by_type.get(Poi.HUT, []):
		var free := _hut_cap(pi) - int(used.get(pi, 0))
		if free > 0:
			room[pi] = free
	return room


## Everyone without a home moves into one with room (families stay where they are); overfull homes
## send their last arrivals out.
func _assign_homes() -> void:
	var used := {}
	for a in _agents:
		if a.home >= 0:
			if a.home >= _pois.size() or int(_pois[a.home].type) != Poi.HUT or int(used.get(a.home, 0)) >= _hut_cap(a.home):
				a.home = -1
			else:
				used[a.home] = used.get(a.home, 0) + 1
	var huts: Array = _by_type.get(Poi.HUT, [])
	for a in _agents:
		if a.home >= 0 or a.fading:
			continue
		var best := -1
		var bd := INF
		for pi in huts:
			if int(used.get(pi, 0)) < _hut_cap(pi):
				var d := _poi_xy(pi).distance_squared_to(a.xy)
				if d < bd:
					bd = d
					best = pi
		if best >= 0:
			a.home = best
			used[best] = used.get(best, 0) + 1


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
		&"woman", &"nahla":
			return {Poi.FIELD: 1.4, Poi.WOODPILE: 0.3, Poi.GROVE: 0.6, Poi.WATER: 1.0}
		&"elder_woman", &"elder_man", &"oru":
			return {Poi.FIELD: 1.0, Poi.WOODPILE: 0.15, Poi.GROVE: 0.3, Poi.WATER: 0.4}
		&"keeper", &"ilu":
			return {Poi.FIELD: 0.6, Poi.WATER: 0.4}
		&"gatherer", &"sela":
			return {Poi.FIELD: 0.7, Poi.WOODPILE: 0.4, Poi.GROVE: 1.5, Poi.WATER: 0.8}
		&"mother":
			return {Poi.FIELD: 1.3, Poi.WATER: 1.0}
		&"toddler":
			return {}
		_:
			return {Poi.FIELD: 0.8, Poi.WOODPILE: 0.2, Poi.GROVE: 0.6, Poi.WATER: 0.8}


## Picks what an agent does next and sends it there. warm = place it at once (setup).
func _decide(a: Agent, warm := false) -> void:
	if a.fading:
		return
	if a.held:
		a.timer = 30.0  # M8: a newcomer waits where the mission put them
		return
	a.running = false
	a.wanderer = false
	a.pole = false
	a.site = -1
	if a.grow_pending:
		_grow(a)
	if clock < _prayer_until:
		_release(a)
		_go_call(a, warm)
		return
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
	if a.variant == &"keeper" or a.variant == &"ilu":
		w[&"worship"] = w[&"worship"] * 2.5 + 0.15  # the shrine keepers tend the shrine through the day
	if a.toddler:
		w[&"work"] = 0.0
	if a.weak:
		# thirsty or hungry: they sit down more, and work less (but the fields still need them)
		w[&"work"] *= 0.25 if a.hard else 0.5
		w[&"rest"] += 1.0 if a.hard else 0.5
		w[&"gather"] *= 0.6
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
			_go_worship(a, warm)
		&"gather":
			if a.child and not a.weak and hour >= 7.0 and hour < 17.5 and _rng.randf() < 0.55:
				_go_play(a, warm)
			else:
				_go_fire(a, warm)
		_:
			_go_rest(a, warm)


func _go_work(a: Agent, warm: bool) -> void:
	# A construction site that wants hands comes first for able adults.
	if a.stage == &"adult" and not a.weak:
		var st := _site_needing_builders()
		if not st.is_empty() and _rng.randf() < 0.9:
			_go_build(a, st, warm)
			return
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


## Prayer at the shrine, or at a prayer totem (nearer ones likelier).
func _go_worship(a: Agent, warm: bool) -> void:
	var totems := []
	for pi in _free_pois(Poi.TOTEM):
		if StringName(_pois[pi].get("kind", &"prayer")) == &"prayer":
			totems.append(pi)
	if not totems.is_empty() and (_by_type.get(Poi.SHRINE, []).is_empty() or _rng.randf() < 0.45):
		_go_poi(a, Poi.TOTEM, &"pray", _rng.randf_range(40.0, 90.0), warm, totems)
		return
	_go_poi(a, Poi.SHRINE, &"pray", _rng.randf_range(45.0, 100.0), warm)


func _go_poi(a: Agent, type: int, clip: StringName, duration: float, warm: bool, only: Array = []) -> void:
	var cands := _free_pois(type) if only.is_empty() else only.duplicate()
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


func _go_fire(a: Agent, warm: bool, sit_only := false) -> void:
	if _fire < 0:
		_go_rest(a, warm)
		return
	var dusk := hour >= 17.5 or hour < 5.5
	var dancing := dusk and not a.elder and _rng.randf() < (0.75 if a.child else 0.5) and _count_dancers() < 22
	if not dusk and a.child and _rng.randf() < 0.3 and _count_dancers() < 6:
		dancing = true  # children dance and play at the fire by day too
	if a.toddler or a.weak or sit_only:
		dancing = false  # too small (or too tired) for the ring: they sit with the others
	a.dancer = dancing
	a.goal_poi = _fire
	var fc := _fire_centre()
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
		a.clip = &"weary" if a.weak else &"sit"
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
	var night := hour >= 21.0 or hour < 5.5
	if a.home < 0:
		if night and _fire >= 0:
			_go_fire(a, warm, true)  # no home: they sleep by the fire
			return
		a.clip = &"weary" if a.weak else &"idle"
		a.timer = 20.0
		_travel(a, a.xy, &"act", warm)
		return
	var door := _poi_xy(a.home)
	if night and a.state == State.INSIDE and not warm:
		a.timer = _rng.randf_range(60.0, 240.0)  # still night: stay in
		return
	if night:
		a.goal_poi = a.home
		a.timer = _rng.randf_range(60.0, 240.0)
		_travel(a, door, &"inside", warm)
	else:
		# rest beside the door, sitting or standing about (the weary sit, heads down)
		var side := Vector2.from_angle(_poi_f(a.home).angle() + PI * 0.5) * _rng.randf_range(-2.2, 2.2)
		a.goal_poi = -1
		a.face = _poi_f(a.home).rotated(_rng.randf_range(-0.6, 0.6))
		if a.weak:
			a.clip = &"weary"
		else:
			a.clip = &"sit" if _rng.randf() < 0.6 else &"idle"
		a.timer = _rng.randf_range(40.0, 110.0)
		_travel(a, door + side + _poi_f(a.home) * _rng.randf_range(0.8, 2.0), &"act", warm)


## A construction site that has fewer builders than it wants: {id, kind, pos, ...} or {}.
func _site_needing_builders() -> Dictionary:
	if _sites.is_empty():
		return {}
	var count := {}
	for a in _agents:
		if a.site >= 0:
			count[a.site] = count.get(a.site, 0) + 1
	var best := {}
	var fewest := 4  # builders a site wants
	for st: Dictionary in _sites:
		var n := int(count.get(int(st.get("id", -1)), 0))
		if n < fewest:
			fewest = n
			best = st
	return best


## Builders: some fetch a pole from the woodpile first, then hammer and lash at the site.
func _go_build(a: Agent, st: Dictionary, warm: bool) -> void:
	a.site = int(st.id)
	a.goal_poi = -1
	var wood := _first(Poi.WOODPILE)
	if wood >= 0 and not warm and _rng.randf() < 0.45:
		a.clip = &"chop"
		a.timer = _rng.randf_range(2.0, 4.0)
		a.face = (_poi_xy(wood) - a.xy).normalized()
		_travel(a, _poi_xy(wood) + Vector2.from_angle(_rng.randf() * TAU) * 1.8, &"pole", warm)
		return
	_to_site(a, st, warm)


func _to_site(a: Agent, st: Dictionary, warm: bool) -> void:
	var c := _to_plane(st.pos)
	var field := StringName(st.get("kind", &"home")) == &"field"
	var spot := c + Vector2.from_angle(_rng.randf() * TAU) * (_rng.randf_range(2.0, 5.0) if field else _rng.randf_range(3.6, 4.4))
	a.site = int(st.id)
	a.clip = &"build"
	a.timer = _rng.randf_range(40.0, 90.0)
	a.face = (c - spot).normalized()
	_travel(a, spot, &"build", warm)


## Called to prayer: kneel in rings before the shrine or totem.
func _go_call(a: Agent, warm: bool) -> void:
	var n := _prayer_n
	_prayer_n += 1
	var row := 0
	var r := 2.8
	while true:
		var per := int(TAU * 0.8 * r / 0.9)
		if n < per:
			break
		n -= per
		row += 1
		r = 2.8 + row * 1.1
	var per_row := int(TAU * 0.8 * r / 0.9)
	# an arc of 0.8 of the circle, open at the back of the shrine
	var to_village := (-_prayer_xy).normalized() if _prayer_xy.length() > 1.0 else Vector2.RIGHT
	var ang := to_village.angle() + (float(n) / maxf(per_row - 1, 1) - 0.5) * TAU * 0.8
	var spot := _prayer_xy + Vector2.from_angle(ang) * r + Vector2(_rng.randf_range(-0.15, 0.15), _rng.randf_range(-0.15, 0.15))
	a.activity = &"worship"
	a.goal_poi = -1
	a.clip = &"pray" if not a.toddler else &"sit"
	a.timer = maxf(_prayer_until - clock, 1.0) + _rng.randf_range(0.0, 6.0)
	a.face = (_prayer_xy - spot).normalized()
	a.pace = 1.0
	_travel(a, spot, &"call", warm)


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
		crowd.appear(a.h, _walk_clip(a), a.speed * a.pace)
		a.fade_t = 0.65


func _arrive(a: Agent) -> void:
	a.route = PackedVector2Array()
	a.ground_goal = _height(a.xy)
	a.dirty = true
	if a.wanderer:
		a.wanderer = false
		_announce_arrival(a)
	if a.held and a.on_arrive == &"joined":
		a.held = false
		a.on_arrive = &"act"
		if _newcomers.all(func(n: Agent) -> bool: return not n.held):
			newcomers_joined.emit()
	match a.on_arrive:
		&"inside":
			a.state = State.INSIDE
			crowd.vanish(a.h)  # steps in through the door
			a.fade_t = 0.65
		&"fire":
			a.state = State.ACT
			var fc := _fire_centre()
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
				if p.type in [Poi.SHRINE, Poi.WOODPILE, Poi.TOTEM]:
					f = (_poi_xy(a.goal_poi) - a.xy).normalized()
				a.want_heading = f.angle() + _rng.randf_range(-0.25, 0.25)
			elif a.face != Vector2.ZERO:
				a.want_heading = a.face.angle()
			a.face = Vector2.ZERO
			crowd.play(a.h, a.clip, _rng.randf_range(0.9, 1.1) * (0.85 if a.elder or a.weak else 1.0))


func _act(a: Agent, dt: float) -> void:
	a.timer -= dt
	_turn(a, dt)
	if a.fade_t > 0.0:
		a.fade_t -= dt
		if a.fade_t <= 0.0:
			crowd.set_flag(a.h, 4, false)  # dissolved in (a newborn, someone out of the door to lie down)
	if a.on_arrive == &"fire" and a.dancer:
		# the ring of dancers turns slowly around the fire
		a.ring_angle += DANCE_OMEGA * dt
		var fc := _fire_centre()
		a.xy = fc + Vector2.from_angle(a.ring_angle) * a.ring_r
		a.want_heading = (fc - a.xy).angle()
	if a.clip == &"idle" and a.state == State.ACT and a.on_arrive in [&"act", &"play"]:
		a.glance -= dt
		if a.glance <= 0.0:
			a.want_heading += _rng.randf_range(-0.9, 0.9)
			a.glance = _rng.randf_range(3.0, 9.0)
	if a.timer > 0.0:
		return
	match a.on_arrive:
		&"fade":
			_fade_step(a)
			return
		&"pole":
			# a pole on the shoulder, off to the site
			var st := _site_by_id(a.site)
			if st.is_empty():
				_decide(a)
				return
			a.pole = true
			a.load = 3
			crowd.set_load(a.h, 3)
			_to_site(a, st, false)
			return
		&"build":
			if a.load > 0:
				a.load = 0
				a.pole = false
				crowd.set_load(a.h, 0)
			_decide(a)
			return
		&"react", &"watch", &"call", &"rain":
			if a.load > 0:
				a.load = 0
				crowd.set_load(a.h, 0)
			_decide(a)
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
				# the harvest goes to the granary (a basket now and then to a home or the fire)
				if _rng.randf() < 0.6:
					load = 1
					var r := _rng.randf()
					dest = _granary if _granary >= 0 and r < 0.75 else (a.home if r < 0.9 else _fire)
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


## The clip a walker plays: walking, carrying, a pole on the shoulder, or running.
func _walk_clip(a: Agent) -> StringName:
	if a.running:
		return _clip_of(a, &"run")
	if a.pole:
		return _clip_of(a, &"carry_pole")
	return &"walk" if a.load == 0 else &"carry"


## The clip itself if the crowd has it baked, else its fallback (TribeDefs.CLIP_FALLBACK).
func _clip_of(a: Agent, clip: StringName) -> StringName:
	return clip if crowd.has_clip(a.variant, clip) else TribeDefs.CLIP_FALLBACK.get(clip, &"idle")


func _play_walk(a: Agent) -> void:
	var clip := _walk_clip(a)
	a.base_speed = crowd.clip_speed(a.variant, clip)
	if a.running:
		a.pace = 1.0 if clip == &"run" else 1.9  # a fast walk until the run clip is baked
	elif a.on_arrive == &"play":
		a.pace = 1.55  # children at play skip and run
	elif not a.wanderer:
		a.pace = 1.0
	if a.weak and not a.running:
		a.pace *= 0.6 if a.hard else 0.75  # thirst and hunger slow them down
	crowd.play(a.h, clip, a.speed * a.pace)


func _turn(a: Agent, dt: float) -> void:
	if a.want_heading == a.heading:
		return
	var diff := wrapf(a.want_heading - a.heading, -PI, PI)
	if absf(diff) < 0.0005:
		a.heading = a.want_heading
		return
	a.heading += clampf(diff, -TURN_RATE * dt, TURN_RATE * dt)


# --- reactions -------------------------------------------------------------------------------------------

## Who can react: outdoors, not fading, not a wanderer still on the road.
func _can_react(a: Agent) -> bool:
	return a.state != State.INSIDE and not a.fading and not a.wanderer


## Stops someone where they are to do `clip` for `t` seconds, facing `toward` (ZERO: as they are).
func _hold(a: Agent, clip: StringName, t: float, toward: Vector2, kind: StringName) -> void:
	_release(a)
	a.route = PackedVector2Array()
	a.state = State.ACT
	a.on_arrive = kind
	a.goal_poi = -1
	a.clip = clip
	a.timer = t
	a.running = false
	if toward != Vector2.ZERO:
		a.want_heading = (toward - a.xy).angle()
	a.dirty = true
	crowd.play(a.h, clip, _rng.randf_range(0.9, 1.1))


func _react_miracle(c: Vector2, radius: float) -> void:
	var n := 0
	var first: Agent = null
	for a in _agents:
		if not _can_react(a) or a.xy.distance_to(c) > radius + 10.0:
			continue
		_hold(a, &"cheer" if not a.hard else &"look_up", _rng.randf_range(3.5, 6.5), c, &"react")
		a.mood = minf(a.mood + 0.05, 1.0)
		n += 1
		if first == null or _rng.randf() < 0.3:
			first = a
	needs.spirit = minf(needs.spirit + 0.08, 1.0)
	if first:
		_bark(first, "bark.green", ["Was that grass there this morning?", "Green! Real green!",
			"The Bloom provides. And Liora."])


func _react_watch(c: Vector2, radius: float) -> void:
	var idle := []
	for a in _agents:
		if _can_react(a) and a.activity in [&"rest", &"gather"] and not a.dancer and a.load == 0 and not a.toddler \
				and a.on_arrive != &"call" and a.xy.distance_to(c) < maxf(radius, 40.0):
			idle.append(a)
	idle.sort_custom(func(x: Agent, y: Agent) -> bool: return x.xy.distance_squared_to(c) < y.xy.distance_squared_to(c))
	for i in mini(idle.size(), 12):
		var a: Agent = idle[i]
		_release(a)
		var away := (a.xy - c).normalized() if a.xy.distance_to(c) > 0.5 else Vector2.from_angle(_rng.randf() * TAU)
		var spot := c + away.rotated(_rng.randf_range(-0.5, 0.5)) * _rng.randf_range(5.0, 8.5)
		a.goal_poi = -1
		a.clip = &"idle"
		a.timer = _rng.randf_range(14.0, 26.0)
		a.face = (c - spot).normalized()
		_travel(a, spot, &"watch", false)


func _react_flee(c: Vector2, radius: float) -> void:
	for a in _agents:
		if not _can_react(a) or a.xy.distance_to(c) > radius + 6.0:
			continue
		_release(a)
		var away := (a.xy - c).normalized() if a.xy.distance_to(c) > 0.3 else Vector2.from_angle(_rng.randf() * TAU)
		var spot := c + away.rotated(_rng.randf_range(-0.4, 0.4)) * (radius + _rng.randf_range(10.0, 18.0))
		a.running = true
		a.goal_poi = -1
		a.load = 0
		crowd.set_load(a.h, 0)
		a.clip = &"idle"
		a.timer = _rng.randf_range(4.0, 8.0)
		a.face = (c - spot).normalized()  # turn round to look back at it
		a.route = PackedVector2Array([spot])  # straight away, no paths
		a.route_i = 0
		a.on_arrive = &"react"
		a.state = State.WALK
		_play_walk(a)


func _react_rain(c: Vector2, radius: float) -> void:
	var drought := _dry_days > 0.5
	var first: Agent = null
	for a in _agents:
		if not _can_react(a) or a.xy.distance_to(c) > radius + 20.0 or a.on_arrive == &"call":
			continue
		if drought and not a.elder and _rng.randf() < 0.6:
			# the first rain after a drought: they dance in it
			_hold(a, &"dance", _rng.randf_range(20.0, 40.0), Vector2.ZERO, &"rain")
		else:
			_hold(a, &"look_up", _rng.randf_range(3.0, 6.0), Vector2.ZERO, &"rain")
		if first == null or _rng.randf() < 0.25:
			first = a
	needs.spirit = minf(needs.spirit + (0.15 if drought else 0.05), 1.0)
	if drought:
		_dry_days = 0.0
	if first:
		_bark(first, "bark.rain", ["Rain! Buckets out, everyone!", "Listen to it on the roofs!",
			"Ah. That's the smell I missed."])


func _announce_arrival(a: Agent) -> void:
	if _rng.randf() < 0.5:
		_bark(a, "bark.wanderer", ["We saw your light from far away.", "Is there water here? Please?",
			"We thought we were the last."])


# --- voices and toasts -----------------------------------------------------------------------------------

## A toast (and `announced`). `key` = a lines.json key whose text replaces `text` when the script has it.
func _announce(text: String, kind: StringName, key: String, who := "") -> void:
	text = _text(key, [text]) if key != "" else text
	text = text.replace("{name}", who)
	announced.emit(text, kind)
	if quiet or _silent():
		return
	GameUI.notify(text, kind)


## A bark over someone's head (a random line of the script group `key`, else one of `fallback`).
func _bark(a: Agent, key: String, fallback: Array) -> void:
	var text := _text(key, fallback)
	announced.emit(text, &"bark")
	if quiet or _silent():
		return
	var speaker := &"child" if a.child else (&"elder" if a.elder and a.sex == &"m" else (&"villager_f" if a.sex == &"f" else &"villager_m"))
	Dialogue.bark(speaker, text, _world(a) + _plane_dir(a.xy) * 2.2 * a.size)


## A line in the dialogue box (the Elder's plea, the echo), unless a story line is speaking.
func _say(speaker: StringName, key: String, fallback: String) -> void:
	var text := Dialogue.line(key + ".1") if key != "" else fallback
	if text == key + ".1" or text == "":
		text = fallback
	announced.emit(_strip(text), &"plea")
	if quiet or _silent() or Dialogue.busy:
		return
	Dialogue.say(speaker, text)


## A script line by key (a group key picks one at random), or one of the fallbacks; no {emotion} tag.
func _text(key: String, fallback: Array) -> String:
	var t := ""
	if key != "" and has_node(^"/root/Dialogue"):
		t = Dialogue.line(key)
		if t == key:
			t = ""
	if t == "":
		t = fallback[_rng.randi() % fallback.size()]
	return _strip(t)


const EMOTIONS := ["greet", "happy", "worried", "question", "thanks", "awe", "calm", "stir", "warm", "sorrow", "urgent"]


## The text without its {emotion} tag (Dialogue reads it for the voice; {name} stays for us to fill).
static func _strip(t: String) -> String:
	if t.begins_with("{"):
		var e := t.find("}")
		if e > 0 and t.substr(1, e - 1) in EMOTIONS:
			return t.substr(e + 1).strip_edges()
	return t


func _someone(pred: Callable) -> Agent:
	var cands := _agents.filter(pred)
	return cands[_rng.randi() % cands.size()] if not cands.is_empty() else null


## On hover, a small bubble over a villager: their name and how they are.
func _hover() -> void:
	if Shot.active() or _frozen():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var heart := _world_xy(Vector2.ZERO)
	if cam.global_position.distance_to(heart) > 160.0:
		_hovered = null
		return
	var m := get_viewport().get_mouse_position()
	var best: Agent = null
	var bd := 26.0 * 26.0
	for a in _agents:
		if a.state == State.INSIDE or a.fading:
			continue
		var head := _world(a) + _plane_dir(a.xy) * 1.2 * a.size
		if cam.is_position_behind(head):
			continue
		var d := cam.unproject_position(head).distance_squared_to(m)
		if d < bd:
			bd = d
			best = a
	if best != _hovered:
		_hovered = best
		if best and clock - _hover_t > 0.6:
			_hover_t = clock
			GameUI.bubble(_describe(best), _world(best) + _plane_dir(best.xy) * 2.3 * best.size, 2.4)


func _describe(a: Agent) -> String:
	var who := BloomNames.called(a.name, a.stage)
	var how := ""
	if a.water < TribeNeeds.NEED_LOW and a.food < TribeNeeds.NEED_LOW:
		how = "thirsty and hungry"
	elif a.water < TribeNeeds.NEED_LOW:
		how = "thirsty"
	elif a.food < TribeNeeds.NEED_LOW:
		how = "hungry"
	elif a.home < 0:
		how = "without a home"
	elif a.site >= 0:
		how = "building"
	elif a.mood > 0.8:
		how = "joyful"
	elif a.mood > 0.6:
		how = "content"
	elif a.mood > 0.4:
		how = "uneasy"
	else:
		how = "sorrowful"
	return "%s · %s" % [who, how]


# --- places and slots ------------------------------------------------------------------------------

func _read_village() -> void:
	var o: Vector3 = Vector3.ZERO
	var src: Array = village.get("pois")
	for p in src:
		o += (p.pos as Vector3).normalized()
	_center = o.normalized() if o.length() > 0.01 else Vector3.UP
	_e1 = _center.cross(Vector3.UP if absf(_center.y) < 0.95 else Vector3.RIGHT).normalized()
	_e2 = _center.cross(_e1)
	_read_pois()


func _read_pois() -> void:
	var src: Array = village.get("pois")
	var path_count := 0
	for p in src:
		if p.type == Poi.PATH:
			path_count += 1
	var rebuild_paths := path_count != _paths.size()
	_pois.clear()
	_by_type.clear()
	if rebuild_paths:
		_paths = PackedVector2Array()
		_path_links.clear()
		_route_cache.clear()
	for p in src:
		_add_place_from(p)
		if rebuild_paths and p.type == Poi.PATH:
			_paths.append(_pois[_pois.size() - 1].xy)
	_synced = src.size()
	_fire = _first(Poi.FIRE)
	_granary = _first(Poi.GRANARY)
	if _granary < 0:
		# no granary yet: the storehouse (or a granary building) takes the harvest at its door
		var bs: Variant = village.get("buildings")
		for b: Dictionary in (bs if bs is Array else []):
			if String(b.get("id", "")) in ["granary", "storehouse"]:
				var bxy := _to_plane(b.pos)
				var toward := (-bxy).normalized() if bxy.length() > 0.5 else Vector2.RIGHT
				_granary = _add_place(Poi.GRANARY, bxy + toward * (float(b.get("radius", 2.0)) + 0.8), toward, 3, {})
				break
	if not rebuild_paths:
		return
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


func _add_place_from(p: Dictionary) -> int:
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
	return idx


## A place of the tribe's own (open water, the storehouse door): like a village POI.
func _add_place(type: int, xy: Vector2, f: Vector2, capacity: int, extra: Dictionary) -> int:
	var p := {type = type, pos = _world_xy(xy), facing = _e1 * f.x + _e2 * f.y, capacity = capacity, own = true}
	p.merge(extra)
	return _add_place_from(p)


## The village changed (a home or field built, a site begun, a totem placed): read its places again and
## put everyone's home and goal back on the same spots.
func _sync_village() -> void:
	var own := []
	for pi in _by_type.get(Poi.WATER, []):
		if _pois[pi].get("own", false):
			own.append(_pois[pi])
	var homes := {}
	var goals := {}
	for a in _agents:
		if a.home >= 0:
			homes[a] = _poi_xy(a.home)
		if a.goal_poi >= 0:
			goals[a] = [int(_pois[a.goal_poi].type), _poi_xy(a.goal_poi), a.goal_slot]
	_read_pois()
	for p: Dictionary in own:
		_add_place(Poi.WATER, p.xy, p.f, int(p.capacity), {open = true})
	for a in _agents:
		a.home = _find_place(Poi.HUT, homes[a]) if homes.has(a) else -1
		if goals.has(a):
			var g: Array = goals[a]
			a.goal_poi = _find_place(g[0], g[1])
			if a.goal_poi >= 0 and int(g[2]) >= 0 and not _pois[a.goal_poi].used.has(g[2]):
				_pois[a.goal_poi].used[g[2]] = a
			else:
				a.goal_slot = -1
		else:
			a.goal_poi = -1
	if _fire < 0:
		for a in _agents:
			a.dancer = false
	_assign_homes()


func _find_place(type: int, xy: Vector2) -> int:
	for pi in _by_type.get(type, []):
		if _poi_xy(pi).distance_to(xy) < 0.6:
			return pi
	return -1


func _connect_village() -> void:
	for s in [&"home_built", &"field_built"]:
		if village.has_signal(s):
			village.connect(s, _on_village_built.bind(&"field" if s == &"field_built" else &"home"))
	if village.has_signal(&"site_changed"):
		village.connect(&"site_changed", func(_s: Dictionary) -> void: _sites_timer = 0.0)
	# New places outside a finished home or field (a totem, a hamlet's fire): re-read them once per frame.
	if village.has_signal(&"pois_changed"):
		village.connect(&"pois_changed", _sync_village, CONNECT_DEFERRED)


func _on_village_built(_poi: int, kind: StringName) -> void:
	_sync_village()
	_sites_timer = 0.0
	if kind == &"field":
		_retry[&"field"] = maxf(_retry[&"field"], day + 0.4)  # let the new field's yield show first


func _site_by_id(id: int) -> Dictionary:
	for st: Dictionary in _sites:
		if int(st.get("id", -1)) == id:
			return st
	return {}


## Props wave 2: the middle of the fire. `_fire` is the first FIRE place, which is a bench seat 3 m out (Village._layout), so the
## gatherings used to ring that seat, and the sitters' first row ran through the flames. The FIRE places stand symmetric
## round the fire, so their mean is its middle.
func _fire_centre() -> Vector2:
	var l: Array = _by_type.get(Poi.FIRE, [])
	if l.is_empty():
		return Vector2.ZERO
	var c := Vector2.ZERO
	for i: int in l:
		c += _poi_xy(i)
	return c / float(l.size())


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
		Poi.TOTEM:
			return maxi(cap * 2, 10)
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
	if a.goal_poi >= 0 and a.goal_slot >= 0 and a.goal_poi < _pois.size():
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
		Poi.SHRINE, Poi.TOTEM:
			# kneeling in arcs before the shrine
			var row := s / 5
			var k := s % 5
			var r := (2.6 if p.type == Poi.SHRINE else 1.8) + row * 1.15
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
			if j >= _agents.size():
				continue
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


## World position on the ground at a plane point.
func _world_xy(xy: Vector2) -> Vector3:
	return _plane_dir(xy) * (data.radius + _height(xy))


func _world(a: Agent) -> Vector3:
	return _plane_dir(a.xy) * (data.radius + a.ground)


func _xform(a: Agent) -> Transform3D:
	var dir := _plane_dir(a.xy)
	var up := dir
	var f3 := _e1 * cos(a.heading) + _e2 * sin(a.heading)
	f3 = (f3 - up * f3.dot(up)).normalized()
	return Transform3D(Basis(up.cross(f3), up, f3).scaled(Vector3.ONE * a.size), dir * (data.radius + a.ground - 0.02))


# --- saving --------------------------------------------------------------------------------------------

## The people (names, ages, needs, homes, where they are), the stores and the clock (SaveGame "tribe").
func save_state() -> Dictionary:
	var ps := []
	for a in _agents:
		if a.fading or a.held:
			continue  # (M8: newcomers still waiting are the mission's to make again)
		var home: Array = []
		if a.home >= 0:
			home = [_poi_xy(a.home).x, _poi_xy(a.home).y]
		ps.append({n = a.name, s = String(a.sex), v = String(a.variant), age = a.age, life = a.lifespan,
			w = a.water, f = a.food, m = a.mood, d = a.distress, fr = a.frailty, home = home, xy = [a.xy.x, a.xy.y],
			look = [a.look.r, a.look.g, a.look.b, a.look.a], sp = a.speed, sz = a.size})
	return {version = 1, day = day, needs = needs.save_state(), people = ps, wanderers_at = _wanderers_at,
		dry_days = _dry_days, status = {water = String(_status[&"water"]), food = String(_status[&"food"])}}


func load_state(d: Dictionary) -> void:
	if crowd == null:
		_pending_load = d  # applied at the end of setup()
		return
	for a in _agents:
		_release(a)
		_free_handle(a.h, a.variant)
	_agents.clear()
	_newcomers.clear()
	_dead.clear()
	_names.clear()
	_grid.clear()
	_hovered = null
	day = float(d.get("day", day))
	_econ_day = day
	for p: Dictionary in d.get("people", []):
		var v := StringName(p.get("v", "woman"))
		if not crowd.has_variant(v):
			v = Population.variant_for(Population.stage_of(float(p.age)), StringName(p.get("s", "f")), &"", _rng, crowd.has_variant)
		var a := _new_agent(v, float(p.get("age", 20.0)))
		_names.erase(a.name)
		a.name = String(p.get("n", a.name))
		_names[a.name] = true
		a.sex = StringName(p.get("s", "f"))
		a.lifespan = float(p.get("life", a.lifespan))
		a.water = float(p.get("w", 0.8))
		a.food = float(p.get("f", 0.8))
		a.mood = float(p.get("m", 0.6))
		a.distress = float(p.get("d", 0.0))
		a.frailty = float(p.get("fr", a.frailty))
		a.speed = float(p.get("sp", a.speed))
		a.size = float(p.get("sz", a.size))
		var lk: Array = p.get("look", [])
		if lk.size() == 4:
			a.look = Color(lk[0], lk[1], lk[2], lk[3])
			crowd.set_look(a.h, a.look)
		var xy: Array = p.get("xy", [0.0, 0.0])
		a.xy = Vector2(xy[0], xy[1])
		var home: Array = p.get("home", [])
		a.home = _find_place(Poi.HUT, Vector2(home[0], home[1])) if home.size() == 2 else -1
		a.ground = _height(a.xy)
		a.ground_goal = a.ground
		a.need_day = day
		a.weak = a.water < TribeNeeds.NEED_LOW or a.food < TribeNeeds.NEED_LOW
		a.hard = a.water <= 0.01 or a.food <= 0.01
		crowd.set_flag(a.h, WEARY_FLAG, a.weak)
	_add_named_people()  # M8 villagers
	needs.load_state(d.get("needs", {}))
	_wanderers_at = float(d.get("wanderers_at", -1.0))
	_dry_days = float(d.get("dry_days", 0.0))
	var st: Dictionary = d.get("status", {})
	_status[&"water"] = StringName(st.get("water", "ok"))
	_status[&"food"] = StringName(st.get("food", "ok"))
	_assign_homes()
	needs.tally(_agents)
	for a in _agents:
		a.state = State.ACT
		_decide(a, true)
	if _agents.is_empty() and _wanderers_at < 0.0:
		_wanderers_at = day + WANDER_DELAY
	_refresh_summary()
