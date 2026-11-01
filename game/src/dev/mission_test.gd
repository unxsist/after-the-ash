extends Node
## Mission harness: runs main.tscn (village view, no title) and either plays the First Rain mission
## with an autoplay driver that acts like a player, or probes how fast life climbs the site's hill.
##
## Run from game/ through the heavy lock. --fixed-fps F makes every frame 1/F game seconds; --speed=S
## multiplies that (Engine.time_scale), and the world simulation is kept at 60 steps per game second.
##   godot --rendering-driver vulkan --fixed-fps 2 res://scenes/dev/mission_test.tscn -- --speed=2
##   ... -- --probe=A            hill experiment (A rain+seeds, B spring+rain+seeds, C ring rains+seeds)
## The 3D view stays off (fast) unless --shot=DIR/prefix is given: then key moments are captured with
## the UI (<prefix>_<moment>.jpg, --shot-size, default 1280x720).

var main: Node3D
var data: PlanetData
## Game seconds since the world was ready.
var t := 0.0
var _steps_carry := 0.0
var _ready_world := false


func _ready() -> void:
	if not Shot.args.has("view"):
		Shot.args["view"] = "village"
	Shot.args["no-mission"] = ""  # this harness starts the mission itself
	if Shot.active():
		Shot.hold()  # never released: captures are taken here
	Engine.time_scale = float(Shot.arg("speed", "1"))
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	_wait_world.call_deferred()


func _wait_world() -> void:
	while main.get("caster") == null or main.get("world") == null or not main.data.is_ready():
		await get_tree().process_frame
	data = main.data
	# One readback so the CPU copy carries the live state.
	await data.refreshed
	_ready_world = true
	if not Shot.active():
		get_viewport().disable_3d = true
		if main.terrain:
			main.terrain.process_mode = Node.PROCESS_MODE_DISABLED
	print("[test] world ready at speed %.1f" % Engine.time_scale)
	if Shot.args.has("probe"):
		_probe(String(Shot.arg("probe", "A")))


func _process(delta: float) -> void:
	if not _ready_world:
		return
	t += delta
	# Keep the simulation at 60 steps per game second however long a frame is.
	_steps_carry += delta * main.world.steps_per_second
	var n := int(_steps_carry)
	_steps_carry -= n
	main.world.fixed_steps_per_frame = maxi(n, 1)


# --- Probe: life on the hill ---------------------------------------------------------------------

func _probe(plan: String) -> void:
	var site: Vector3 = main.site_dir
	var village_c: Vector3 = (main.village.get("center") as Vector3).normalized() if main.village else main.oasis_dir
	print("[probe] site %.0f m from the village heart, h %.1f; ring 30 m mean h %.1f" % [
		site.angle_to(village_c) * data.radius, data.height_at(site), _ring_mean(site, 30.0, 0)])
	_ring_log(site)
	var c := _ground(site)
	match plan:
		"A":
			main.caster.try_cast(&"rain", c, true)
			await _wait(15.0)
			for i in 8:
				main.caster.try_cast(&"seed", _ground(_ring_dir(site, 30.0, i * TAU / 8.0)), true)
				await _wait(1.5)
		"B":
			main.caster.try_cast(&"spring", c, true)
			main.caster.try_cast(&"rain", c, true)
			await _wait(15.0)
			for i in 8:
				main.caster.try_cast(&"seed", _ground(_ring_dir(site, 30.0, i * TAU / 8.0)), true)
				await _wait(1.5)
		"C":
			for i in 4:
				main.caster.try_cast(&"rain", _ground(_ring_dir(site, 26.0, i * TAU / 4.0)), true)
				await _wait(3.0)
			await _wait(8.0)
			for i in 8:
				main.caster.try_cast(&"seed", _ground(_ring_dir(site, 30.0, i * TAU / 8.0)), true)
				await _wait(1.5)
		"D":
			# Seeds alone on the dry hill.
			for i in 8:
				main.caster.try_cast(&"seed", _ground(_ring_dir(site, 30.0, i * TAU / 8.0)), true)
				await _wait(1.5)
	await _wait(float(Shot.arg("probe-seconds", "240")))
	print("[probe] done at t=%.0f" % t)
	get_tree().quit()


func _ring_log(site: Vector3) -> void:
	while true:
		var life := _ring_mean(site, 30.0, 1)
		print("[probe] t=%5.0f  ring30 life %.3f (main's test)  moist %.2f  ash %.2f  wet %.2f | ring15 life %.2f | ring45 life %.2f | world life %.3f" % [
			t, life, _ring_mean(site, 30.0, 2), _ring_mean(site, 30.0, 3), _ring_mean(site, 30.0, 4),
			_ring_mean(site, 15.0, 1), _ring_mean(site, 45.0, 1), data.life_fraction])
		await _wait(5.0)


## Mean over 12 points on a ring: 0 height, 1 life, 2 moisture, 3 ash, 4 wetness (surface2.g).
func _ring_mean(c: Vector3, radius_m: float, what: int) -> float:
	var acc := 0.0
	for k in 12:
		var d := _ring_dir(c, radius_m, k * TAU / 12.0)
		match what:
			0: acc += data.height_at(d)
			1: acc += data.surface_at(d).g
			2: acc += data.surface_at(d).b
			3: acc += data.surface_at(d).r
			4: acc += data.surface2_at(d).g
	return acc / 12.0


## Same frame as Main's site check (t = c x UP), so ring points line up with its samples.
func _ring_dir(c: Vector3, radius_m: float, a: float) -> Vector3:
	var tt := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := c.cross(tt)
	return (c + (tt * cos(a) + b * sin(a)) * radius_m / data.radius).normalized()


func _ground(d: Vector3) -> Vector3:
	return d.normalized() * (data.radius + maxf(data.height_at(d.normalized()), 0.0))


## Waits `s` game seconds.
func _wait(s: float) -> void:
	var until := t + s
	while t < until:
		await get_tree().process_frame
