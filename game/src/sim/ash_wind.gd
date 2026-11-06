class_name AshWind
extends Node
## The Stillness's ash wind (Mission 2, docs/story.md "Roots Against the Wind"): a grey front that rises on a dead
## plain (the Pale Reach) and drifts along a great circle over the village fields. Where it passes, dry, bare,
## unrooted land takes ash again and young growth wilts; wet soil, water, marsh and roots shelter the ground
## (WorldSim.Brush.ASH_WIND in brush.glsl; exposure() is the same rule on the CPU copy). Sheltered ground also
## breaks the front: crossing it costs strength (SpellPhysics.ASH_WIND.absorb), so a marsh across its path leaves
## only a breath of it for the fields.
##
## States: idle (nothing), gathering (the front stands on the horizon: dust only, no brush), storm (it moves
## `speed` m per nominal game second from `storm_from` to `storm_to` metres along the path, brushing the world),
## fading (it dies down where it stopped), done. Time follows the simulation (WorldSim.sim_clock), so the front
## keeps pace with the ash it lays on a slow machine.
##
## The mission owns it (RootsWind) and saves where it stands; the brush is transient (not saved by WorldSim), so a
## continued journey starts the step again rather than doubling the wind. Visuals: AshWindFx (src/fx/).

signal storm_finished
## The front lost strength crossing sheltered ground (strength 0..1, for a toast the first time it breaks).
signal weakened(strength: float)

const P := SpellPhysics.ASH_WIND
## The front's half-depth along the path, as a share of its half-width (brush.glsl's 0.5).
const DEPTH := 0.75
## Points sampled along the leading edge for shelter_ahead().
const SAMPLES := 9
## Seconds the front takes to die down after the storm.
const FADE_S := 8.0

var data: PlanetData
var world: WorldSim
## The path: from `origin` (the Pale Reach) over `target` (the fields), `length_m` long in all.
var origin := Vector3.ZERO
var target := Vector3.ZERO
var length_m := 0.0
## The front's centre, metres along the path from the origin.
var along := 0.0
## 0..1: the brush's amount scale (1 at the start of the storm).
var strength := 0.0
var state := &"idle"
var storm_from := 0.0
var storm_to := 0.0
var half_width_m: float = P.half_width_m
var speed: float = P.speed
## Strength lost on sheltered ground so far (for reports).
var absorbed := 0.0
## The visual (AshWindFx) when there is a scene to show it in.
var fx: Node3D
## Dev and tests: no visuals.
var headless := false

var _axis := Vector3.UP
var _effect := -1
var _clock := -1.0
var _fade_left := 0.0
var _told := false


## The path from `from_dir` over `to_dir`, continuing `past_m` beyond it.
func setup(p_data: PlanetData, p_world: WorldSim, from_dir: Vector3, to_dir: Vector3, past_m := 35.0) -> void:
	data = p_data
	world = p_world
	origin = from_dir.normalized()
	target = to_dir.normalized()
	_axis = origin.cross(target)
	_axis = _axis.normalized() if _axis.length_squared() > 1e-12 else origin.cross(Vector3.UP if absf(origin.y) < 0.9 else Vector3.RIGHT).normalized()
	length_m = origin.angle_to(target) * data.radius + past_m


## Metres from the origin to the target (the fields).
func target_m() -> float:
	return origin.angle_to(target) * data.radius


## A point `m` metres along the path (a direction from the planet centre).
func point_at(m: float) -> Vector3:
	return origin.rotated(_axis, m / data.radius).normalized()


## The front's centre now.
func centre() -> Vector3:
	return point_at(along)


## The unit tangent at `dir` pointing downwind (along the path).
func heading_at(dir: Vector3) -> Vector3:
	return _axis.cross(dir.normalized()).normalized()


func heading() -> Vector3:
	return heading_at(centre())


## The front stands `at_m` metres along the path: dust on the horizon, no ash yet.
func gather(at_m: float) -> void:
	along = at_m
	state = &"gathering"
	strength = 0.0
	_stop_brush()
	_ensure_fx()


## The storm: the front moves from `from_m` to `to_m` along the path at `speed`, at full strength.
func start_storm(from_m: float, to_m: float) -> void:
	storm_from = from_m
	storm_to = to_m
	along = from_m
	strength = 1.0
	absorbed = 0.0
	_told = false
	state = &"storm"
	_clock = world.sim_clock if world else -1.0
	_ensure_fx()
	_update_brush()


## Seconds the storm lasts from `from_m` to `to_m`.
func storm_seconds(from_m: float, to_m: float) -> float:
	return absf(to_m - from_m) / speed


## 0..1 of the way through the storm (1 once it is over).
func progress() -> float:
	match state:
		&"storm":
			return clampf((along - storm_from) / maxf(storm_to - storm_from, 0.01), 0.0, 1.0)
		&"fading", &"done":
			return 1.0
	return 0.0


func is_over() -> bool:
	return state == &"fading" or state == &"done"


## Ends everything at once (the mission leaves, or a test is done).
func stop() -> void:
	_stop_brush()
	state = &"done"
	strength = 0.0
	if fx and is_instance_valid(fx):
		fx.call("stop")  # it fades out and frees itself
	fx = null


func _process(delta: float) -> void:
	if state == &"idle" or state == &"done":
		return
	# Nominal game seconds of simulation since the last frame (the mission's own clock when there is no world).
	var dt := delta
	if world:
		if _clock < 0.0:
			_clock = world.sim_clock
		dt = world.sim_clock - _clock
		_clock = world.sim_clock
	step(dt)
	if fx and is_instance_valid(fx) and fx.has_method("follow"):
		fx.call("follow", self)


## Advances the front by `dt` nominal game seconds (also used by tests).
func step(dt: float) -> void:
	match state:
		&"storm":
			along = minf(along + speed * dt, storm_to)
			var s := shelter_ahead()
			if s > 0.02 and strength > P.min_strength:
				var lost := minf(dt * float(P.absorb) * s, strength - float(P.min_strength))
				strength -= lost
				absorbed += lost
				if not _told and absorbed > 0.25:
					_told = true
					weakened.emit(strength)
			_update_brush()
			if along >= storm_to - 0.01:
				state = &"fading"
				_fade_left = FADE_S
				storm_finished.emit()
		&"fading":
			_fade_left -= dt
			strength = maxf(strength - dt / FADE_S, 0.0)
			_update_brush()
			if _fade_left <= 0.0:
				_stop_brush()
				state = &"done"
				strength = 0.0
				if fx and is_instance_valid(fx):
					fx.call("stop")


# --- The world ------------------------------------------------------------------------------------

## How much of the ash wind reaches the ground (0 sheltered .. 1 fully exposed): the rule of brush.glsl's ASH_WIND.
## `moisture` = soil water 0..1, `water_m` = depth of water on the ground, `h` = height above sea level.
static func exposure(life: float, moisture: float, marsh: float, roots: float, water_m: float, h: float) -> float:
	if h < 0.3:
		return 0.0
	var soaked := smoothstep(0.72, 0.95, moisture)  # rain-soaked: ordinary damp soil (about 0.7 on this world) shelters nothing
	var pooled := smoothstep(0.004, 0.03, water_m)
	var shelter := clampf(maxf(maxf(marsh * 1.4, smoothstep(0.5, 0.85, roots)), maxf(soaked, pooled)), 0.0, 1.0)
	return 1.0 - shelter


## What one simulated second of the full-strength front does to a point at its core (brush.glsl), for tests and
## tuning: the new {ash, life, moisture}.
static func apply_second(ash: float, life: float, moisture: float, marsh: float, roots: float, water_m: float, h: float,
		strength := 1.0) -> Dictionary:
	var e := exposure(life, moisture, marsh, roots, water_m, h)
	var amt: float = float(P.amount) * strength
	var young := 1.0 - 0.35 * smoothstep(0.6, 0.95, life)
	return {ash = clampf(ash + amt * e * (1.0 - 0.6 * life), 0.0, 1.0),
		life = clampf(life - float(P.wilt) * strength * e * young * life, 0.0, 1.0),
		moisture = clampf(moisture - amt * 1.3 * e, 0.0, 1.0)}


## The same exposure from the CPU copy of the world (moisture from the surface, marsh and roots from the cover,
## running and standing water from surface2's wetness, which is the depth over 5 cm).
static func exposure_at(planet: PlanetData, dir: Vector3) -> float:
	var s := planet.surface_at(dir)
	var cv := planet.cover_at(dir)
	return exposure(s.g, s.b, cv.r, cv.g, planet.surface2_at(dir).g * 0.05, planet.height_at(dir))


## How strongly the ground at `dir` breaks the front (0..1): marsh, bound roots and pools. (M8 integration: not damp soil,
## or the green land around any village broke it long before a Wetland could matter, and it reached the fields at its floor.)
static func breaks_at(planet: PlanetData, dir: Vector3) -> float:
	return clampf(maxf(maxf(planet.cover_at(dir).r * 1.4, smoothstep(0.5, 0.85, planet.cover_at(dir).g)),
		smoothstep(0.004, 0.03, planet.surface2_at(dir).g * 0.05)), 0.0, 1.0)


## Share of the front's leading edge standing on ground that breaks it (0..1). Sea and lakes don't count: the
## front crosses open water unbroken.
func shelter_ahead() -> float:
	var c := centre()
	var fwd := heading_at(c)
	var side := c.cross(fwd).normalized()
	var lead := c.rotated(side, half_width_m * DEPTH * 0.6 / data.radius)  # a little ahead of the centre
	var sheltered := 0.0
	var land := 0
	for i in SAMPLES:
		var k := (float(i) / (SAMPLES - 1) - 0.5) * 2.0 * 0.85
		var p := lead.rotated(fwd, k * half_width_m / data.radius).normalized()
		if data.height_at(p) < 0.3:
			continue
		land += 1
		sheltered += breaks_at(data, p)
	return sheltered / float(land) if land > 0 else 0.0


## The tangent frame brush.glsl uses at a centre `c` (t, b): the travel angle is measured in it.
static func frame(c: Vector3) -> Array[Vector3]:
	var t := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	return [t, c.cross(t)]


## The brush's travel angle (p1) at centre `c` for a downwind tangent `fwd`.
static func travel_angle(c: Vector3, fwd: Vector3) -> float:
	var f := frame(c)
	return atan2(fwd.dot(f[1]), fwd.dot(f[0]))


func _update_brush() -> void:
	if world == null:
		return
	var c := centre()
	var fields := {dir = c, radius = half_width_m / data.radius, amount = float(P.amount) * strength,
		p0 = float(P.wilt) * strength, p1 = travel_angle(c, heading_at(c))}
	if _effect >= 0 and world.update_effect(_effect, fields):
		return
	_effect = world.add_effect(WorldSim.Brush.ASH_WIND, c, half_width_m, fields.amount, -1.0)
	world.update_effect(_effect, {p0 = fields.p0, p1 = fields.p1, transient = true})


func _stop_brush() -> void:
	if _effect >= 0 and world:
		world.stop_effect(_effect)
	_effect = -1


func _ensure_fx() -> void:
	if headless or fx != null or not ResourceLoader.exists("res://src/fx/ash_wind_fx.gd"):
		return
	fx = (load("res://src/fx/ash_wind_fx.gd") as Script).new()
	fx.name = "AshWindFx"
	add_child(fx)
	fx.call("follow", self)


func _exit_tree() -> void:
	_stop_brush()


# --- Saving (by the mission) -------------------------------------------------------------------------

func save_state() -> Dictionary:
	return {origin = origin, target = target, length = length_m, along = along, strength = strength,
		state = String(state), storm_from = storm_from, storm_to = storm_to}


func load_state(d: Dictionary) -> void:
	if d.is_empty():
		return
	var o: Vector3 = d.get("origin", origin)
	var t: Vector3 = d.get("target", target)
	setup(data, world, o, t, float(d.get("length", length_m)) - o.angle_to(t) * data.radius)
	along = float(d.get("along", 0.0))
	storm_from = float(d.get("storm_from", 0.0))
	storm_to = float(d.get("storm_to", 0.0))
	strength = float(d.get("strength", 0.0))
	state = StringName(d.get("state", "idle"))
