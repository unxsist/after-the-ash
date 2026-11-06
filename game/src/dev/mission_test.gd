extends Node
## Mission harness: runs main.tscn (village view, no title) and either plays a mission with an autoplay
## driver that acts like a player, or probes how fast life climbs the site's hill.
## M8: --mission=2 plays Roots Against the Wind (the site starts awake, the afternoon light), --chain plays the
## First Rain and then, after its Continue and the breather, Roots Against the Wind.
## --wind-shot (with --shot): a quick look, not a playthrough: Mission 2 from its storm, the front brought close to
## the fields and a root bridge grown to the chosen shore, then two captures (storm, bridge) and quit.
##
## Run from game/ through the heavy lock. --fixed-fps F makes every frame 1/F game seconds; --speed=S
## multiplies that (Engine.time_scale), and the world simulation is kept at 60 steps per game second
## (--sim-rate=X scales that, for quick logic checks only: it slows the ecology relative to the story).
##   godot --rendering-driver vulkan --fixed-fps 2 res://scenes/dev/mission_test.tscn -- --speed=2
##   ... -- --probe=A            hill experiment (A rain+seeds, B spring+rain+seeds, C ring rains+seeds, D seeds)
## Autoplay options: --pre-roll=S (game seconds of world before the mission: the title screen, default
## 45), --think=S (a player's pause before acting on a new objective, default 5), --sloppy (the first
## rain misses the fields, to exercise the hints), --no-autoplay (hints only), --max-game=S (give up).
## The 3D view stays off (fast) unless --shot=DIR/prefix is given: then key moments are captured with
## the UI (<prefix>_<moment>.jpg, use --shot-size=1280x720 or less).

var main: Node3D
var data: PlanetData
## Game seconds since the world was ready.
var t := 0.0
var _steps_carry := 0.0
var _ready_world := false
var _wall0 := 0
var director: MissionDirector
var fr: FirstRain
var rw: RootsWind
var _step_t := {}
var _durations: Array = []
var _think := 5.0
var _shots := 0
## The mission emitted mission_completed (the director's `finished` comes earlier, when the complete
## screen opens).
var _done := false


func _ready() -> void:
	if Shot.args.has("check"):
		# Compile the mission scripts and quit (headless, no planet).
		for path in ["res://src/mission/mission_step.gd", "res://src/mission/first_rain.gd", "res://src/mission/mission_director.gd"]:
			print("[check] ", path, " ", "ok" if load(path) != null else "FAILED")
		get_tree().quit()
		return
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
	_wall0 = Time.get_ticks_msec()
	if not Shot.active():
		get_viewport().disable_3d = true
		if main.terrain:
			main.terrain.process_mode = Node.PROCESS_MODE_DISABLED
	else:
		# Render only around captures (a software GPU), or all the time with --realtime (a real one).
		if not Shot.args.has("realtime"):
			(Shot.get("_vp") as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
		else:
			_realtime_stats()
	print("[test] world ready at speed %.1f" % Engine.time_scale)
	if Shot.args.has("probe"):
		_probe(String(Shot.arg("probe", "A")))
	else:
		_start_mission()


func _process(delta: float) -> void:
	if not _ready_world:
		return
	t += delta
	# Keep the simulation at 60 steps per game second however long a frame is. (--realtime: the game's own pacing. Forcing
	# at least one step a frame ran the world three times too fast at 180 fps.)
	if Shot.args.has("realtime"):
		return
	_steps_carry += delta * main.world.steps_per_second * float(Shot.arg("sim-rate", "1"))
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
		print("[probe] t=%5.0f (wall %4ds) site %s ring30 life %.3f (main test)  moist %.2f  ash %.2f  wet %.2f | ring15 life %.2f | ring45 life %.2f | world life %.3f" % [
			t, _wall(), main.site.get("state"), life, _ring_mean(site, 30.0, 2), _ring_mean(site, 30.0, 3), _ring_mean(site, 30.0, 4),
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


func _wall() -> int:
	return (Time.get_ticks_msec() - _wall0) / 1000


## Waits `s` game seconds.
func _wait(s: float) -> void:
	var until := t + s
	while t < until:
		await get_tree().process_frame


# --- Autoplay: the mission played like a player would --------------------------------------------

func _start_mission() -> void:
	if Shot.args.has("wind-shot"):
		Shot.args["mission"] = "2"
		Shot.args["mission-from"] = "hold_storm"
		Shot.args["no-autoplay"] = ""
	var pre := float(Shot.arg("pre-roll", "45"))
	print("[test] pre-roll: %.0f game seconds of world before the mission (the title screen)" % pre)
	await _wait(pre)
	_think = float(Shot.arg("think", "5"))
	# The descent arrives in the morning light (Main.begin_descent), and Liora is where Main put her
	# (on the title screen she doesn't wander): at the shrine. Mission 2 follows the First Rain: the afternoon.
	var second := String(Shot.arg("mission", "1")) in ["2", "roots_wind"]
	main.sky.set_local_hour(main.oasis_dir, 13.0 if second else 8.4)
	var shrines: Array = main.village.call("pois_of", TribeDefs.Poi.SHRINE) if main.village else []
	if main.heroine and not shrines.is_empty():
		main.heroine.call("place", (shrines[0].pos as Vector3).normalized(), main.heroine.get("facing"))
	director = MissionDirector.new()
	main.set("mission", director)
	main.add_child(director)
	director.step_started.connect(func(id: StringName) -> void:
		_step_t[id] = t
		print("[test] t=%6.1f (wall %4ds) STEP START %s" % [t, _wall(), id]))
	director.step_completed.connect(func(id: StringName) -> void:
		var dt: float = t - float(_step_t.get(id, t))
		_durations.append([id, dt])
		print("[test] t=%6.1f (wall %4ds) STEP DONE  %s after %.1f s" % [t, _wall(), id, dt]))
	director.mission_completed.connect(_on_mission_completed)
	director.mission_started.connect(_on_mission_started)
	director.chain = Shot.args.has("chain")
	director.start(main)
	_watchdog()
	if Shot.args.has("wind-shot"):
		_wind_shot()
	elif not Shot.args.has("no-autoplay"):
		_autoplay()
	if Shot.args.has("hero-m2"):
		_hero_m2()


## Notes the places a mission picked (and keeps fr / rw pointing at the one running).
func _on_mission_started(id: StringName) -> void:
	fr = director.mission as FirstRain
	rw = director.mission as RootsWind
	print("[test] t=%6.1f (wall %4ds) MISSION START %s" % [t, _wall(), id])
	if fr:
		print("[test] places: shrine %.0f m from the arrival, %d fields, marked field %.0f m from the site, spring spot %.0f m from the site, %d slope waypoints" % [
			fr.shrine_distance(), fr.fields.size(), fr._dist(fr.field.center, main.site_dir) if not fr.field.is_empty() else -1.0,
			fr._dist(fr.spring_spot, main.site_dir), fr.slope_points.size()])
	if rw:
		for f: Dictionary in rw.fields:
			print("[test] a field %.0f m off the fields' middle, %d spots" % [rw._dist(f.center, rw.fields_c), (f.spots as Array).size()])
		var c := rw.crossing()
		print("[test] places: %d fields; the Pale Reach %.0f m out; slope %.0f m from the fields, marsh band %.0f m (%d points); crossing %s" % [
			rw.fields.size(), rw._dist(rw.reach, rw.fields_c), rw._dist(rw.slope, rw.fields_c), rw._dist(rw.wall.centre, rw.fields_c),
			(rw.wall.points as Array).size(), "%s over %.0f m of water, %.0f m from the village" % [c.kind, c.gap_m, rw._dist(c.near, rw._village_dir())] if not c.is_empty() else "none"])


func _on_mission_completed() -> void:
	if director.chain and director.next_mission != &"":
		print("[test] t=%6.1f (wall %4ds) MISSION COMPLETE %s: the next follows" % [t, _wall(), director.mission_id])
		return
	_done = true
	print("[test] t=%6.1f (wall %4ds) MISSION COMPLETE" % [t, _wall()])
	var total := 0.0
	for dd in _durations:
		total += float(dd[1])
		print("[test]   %-12s %6.1f s" % [dd[0], dd[1]])
	print("[test]   total steps %.1f s (%.1f min); mission clock %.1f s" % [total, total / 60.0, director.clock])
	print("[test] history:")
	for h in director.history:
		print("[test]   ", h)
	await _wait(2.0)
	get_tree().quit()


func _watchdog() -> void:
	var limit := float(Shot.arg("max-game", "2400"))
	var stall := float(Shot.arg("max-stall", "400"))
	var start := t
	var last_step: MissionStep = null
	var since := t
	while director and not _done:
		await _wait(5.0)
		if director.current != last_step:
			last_step = director.current
			since = t
		if t - start > limit or t - since > stall:
			print("[test] t=%6.1f GAVE UP: mission stuck in %s" % [t, director.current.id if director.current else &"?"])
			for h in director.history:
				print("[test]   ", h)
			get_tree().quit(1)
			return


func _autoplay() -> void:
	while not _done:
		var s := director.current
		if s == null or not director.active:
			# Mission complete screen: press Continue after a moment (as its button does).
			var scr: Object = director.complete_screen
			if scr and scr.has_signal("continue_pressed"):
				await _wait(3.0)
				await _capture("complete")
				await _wait(3.0)
				print("[test] t=%6.1f press Continue" % t)
				if scr.has_method("_on_chosen"):
					scr.call("_on_chosen", &"continue")
				else:
					scr.emit_signal("continue_pressed")
				await _wait(2.0)
			await _wait(0.5)
			continue
		match s.id:
			&"walk_shrine":
				await _play_walk(s)
			&"rain_fields":
				await _play_rain(s)
			&"seed_fields":
				await _play_seed(s)
			&"spring_hill":
				await _play_spring(s)
			&"climb_slope":
				await _play_slope(s)
			&"green_hill":
				await _play_green(s)
			&"awakening":
				await _play_awakening(s)
			# M8: Roots Against the Wind
			&"wind_rises":
				await _wait(3.0)
				await _capture("wind_rises")
			&"bind_slope":
				await _play_bind(s)
			&"green_wall":
				await _play_wall(s)
			&"hold_storm":
				await _play_storm(s)
			&"bridge":
				await _play_bridge(s)
			&"walk_in":
				await _wait(8.0)
				await _capture("walk_in", rw.cross.get("near", rw.fields_c), 60.0)
			&"build_totem":
				await _play_totem(s)
			&"new_home":
				await _wait(30.0)
				await _capture("new_home")
			&"celebration":
				await _wait(10.0)
				await _capture("dusk")
		await _until_step_over(s)


func _until_step_over(s: MissionStep) -> void:
	while director.current == s and director.active:
		await _wait(0.5)


func _play_walk(s: MissionStep) -> void:
	_look(main.heroine.get("dir"), 45.0)
	await _capture("walk")
	await _wait(_think)
	var to: Vector3 = fr.shrine_spots[0] if not fr.shrine_spots.is_empty() else fr.shrine_dir
	print("[test] t=%6.1f click: walk to the shrine (%.0f m)" % [t, fr.shrine_distance()])
	main.heroine.call("walk_to", to)
	main.caster.last_order_msec = Time.get_ticks_msec()
	GameUI.walk_marker(fr._ground(to))


func _play_rain(s: MissionStep) -> void:
	await _wait(_think)
	_look(fr.field.center, 70.0)
	await _wait(2.0)
	main.caster.select(&"rain")
	await _wait(1.5)
	if Shot.args.has("sloppy"):
		var off: Vector3 = fr.field.center.rotated(fr.field.center.cross(Vector3.UP).normalized(), 55.0 / data.radius)
		await _cast(&"rain", off)
		await _wait(10.0)
	await _cast(&"rain", fr.field.center)
	await _wait(9.0)
	await _capture("rain", fr.field.center, 55.0)


func _play_seed(s: MissionStep) -> void:
	await _wait(_think)
	var target: Vector3 = fr.field.center
	if not fr.is_damp(target):
		print("[test] t=%6.1f the field dried: rain again first" % t)
		await _cast(&"rain", target)
		await _wait(6.0)
	await _cast(&"seed", target)
	await _wait(10.0)
	await _capture("seed", target, 40.0)


func _play_spring(s: MissionStep) -> void:
	await _wait(_think + 4.0)  # finding the hill
	_look(fr.spring_spot, 90.0)
	await _wait(2.0)
	await _cast(&"spring", fr.spring_spot)
	await _wait(14.0)
	await _capture("spring", fr.spring_spot, 70.0)


## The slope: seeds at the marker (the lowest bare waypoint), rain first where the ground is dry.
func _play_slope(s: MissionStep) -> void:
	await _wait(_think)
	var last_rain := -INF
	while director.current == s and director.active:
		var target := fr.next_slope_point()
		_look(target, 70.0)
		if not fr.is_damp(target) and t - last_rain > 30.0:
			await _cast(&"rain", target)
			last_rain = t
			await _wait(4.0)
			continue
		if not await _cast(&"seed", target):
			await _wait(3.0)
		await _wait(5.0)
		print("[test] t=%6.1f slope %.0f%% (%d of %d), mana %.0f" % [t, fr.slope_progress() * 100.0,
			fr._slope_reached.size(), fr.slope_points.size(), main.caster.mana])


## The climb: rain over the hill when its ground is dry, seeds on the barest stretch of the ring, at
## a player's pace (a few seconds between casts, waiting for mana).
func _play_green(s: MissionStep) -> void:
	await _wait(_think)
	var site: Vector3 = main.site_dir
	print("[test] t=%6.1f hill at the start of the climb: life %.3f (%.0f%% of %.2f), moisture %.2f, ash %.2f, %d of 12 ring points on land" % [
		t, fr.site_life(), fr.site_progress() * 100.0, fr.site_threshold(), _ring_mean(site, 30.0, 2), _ring_mean(site, 30.0, 3), fr.ring_land()])
	await _capture("hill", site, 90.0)
	if director.current != s or not director.active:
		return
	_look(site, 90.0)
	await _cast(&"rain", site)
	var last_rain := t
	await _wait(6.0)
	var shot_half := false
	while director.current == s and director.active:
		var target := fr.barest_ring_point()
		if not fr.is_damp(target) and t - last_rain > 30.0:
			await _cast(&"rain", target)
			last_rain = t
			await _wait(4.0)
			continue
		if not await _cast(&"seed", target):
			await _wait(3.0)
		await _wait(4.0)
		if not shot_half and fr.site_progress() >= 0.5:
			shot_half = true
			await _capture("climb", site, 85.0)
		print("[test] t=%6.1f hill life %.3f (%.0f%%), mana %.0f, world life %.3f" % [t, fr.site_life(),
			fr.site_progress() * 100.0, main.caster.mana, data.life_fraction])


func _play_awakening(s: MissionStep) -> void:
	await _wait(6.0)
	await _capture("awakening")
	while director.current == s and director.active:
		await _wait(0.5)
	await _wait(6.0)
	await _capture("awake")


## Casts like a player: waits for mana, picks the spell, clicks the ground.
func _cast(id: StringName, dir: Vector3) -> bool:
	var cost: float = SpellDefs.def_of(id).cost
	var waited := 0.0
	while main.caster.mana < cost:
		await _wait(0.5)
		waited += 0.5
	if main.caster.selected != id:
		main.caster.select(id)
		await _wait(1.0)
	var ok: bool = main.caster.try_cast(id, _ground(dir.normalized()))
	print("[test] t=%6.1f cast %s %s%s" % [t, id, "ok" if ok else "REFUSED", " (waited %.0f s for mana)" % waited if waited > 0.0 else ""])
	# M7 spells: beyond Liora's reach the click is an order; like a player, wait until she has cast it.
	if ok and main.caster.has_method("has_order") and main.caster.has_order():
		var t0 := t
		print("[test] t=%6.1f   Liora goes in reach first (%.0f m away, reach %.0f m)" % [t, main.caster._hero_dist(dir), SpellDefs.reach_of(id)])
		while main.caster.has_order() and t - t0 < 120.0:
			await _wait(0.5)
		print("[test] t=%6.1f   %s after %.1f s" % [t, "cast" if not main.caster.has_order() else "STILL WALKING", t - t0])
	return ok


# --- M8: Roots Against the Wind ------------------------------------------------------------------

## --wind-shot: the storm near the fields and a root bridge to the far shore, two captures, then quit.
func _wind_shot() -> void:
	while not (director.current and director.current.id == &"hold_storm" and director.active):
		await _wait(0.5)
	rw.wind.along = maxf(rw.wind.target_m() - float(Shot.arg("wind-ahead", "30")), 0.0)
	var c := rw.crossing()
	if not c.is_empty():
		rw._spawn_newcomers()
		var tip := MissionPlaces.move(data, c.far, MissionPlaces.toward(c.far, c.near), 0.8)
		var id := int(main.world.call("add_bridge", c.near, tip, 5.0, 3.0))
		print("[test] t=%6.1f bridge %d over %.0f m to the %s" % [t, id, c.gap_m, c.kind])
	await _wait(14.0 if Shot.args.has("realtime") else 8.0)
	print("[test] t=%6.1f front at %.0f m of %.0f, strength %.2f, the fields keep %.0f%%" % [t, rw.wind.along,
		rw.wind.storm_to, rw.wind.strength, rw.life_kept() * 100.0])
	if rw.wind.fx and not Shot.args.has("realtime"):
		rw.wind.fx.call("fast_forward", 7.0, 0.5)
	if Shot.args.has("realtime"):
		# The player's views of the front: the mission's own, a closer one, a far one, and from the side.
		if Shot.args.has("clean"):
			Dialogue.stop()
			GameUI.set_hud_visible(false)
			for n in get_tree().get_nodes_in_group(&"hud"):
				(n as CanvasItem).visible = false
		var behind := MissionPlaces.move(data, rw.fields_c, rw.upwind, -22.0)
		for v: Array in [[88.0, behind, "game"], [45.0, MissionPlaces.move(data, rw.wind.centre(), rw.wind.heading(), 45.0), "near"],
				[170.0, MissionPlaces.move(data, rw.fields_c, rw.upwind, -40.0), "far"],
				[28.0, MissionPlaces.move(data, rw.fields_c, rw.upwind, -6.0), "low"]]:
			_look_at(v[1], rw.wind.centre(), v[0])
			for i in 6:
				await RenderingServer.frame_post_draw
			_live_save("front_" + String(v[2]))
		get_tree().quit()
		return
	var side := MissionPlaces.turn(rw.fields_c, rw.upwind, 90.0)
	var at := MissionPlaces.move(data, MissionPlaces.move(data, rw.fields_c, rw.upwind, 5.0), side, 45.0)
	_look_at(at, rw.wind.centre(), 70.0)
	await _capture("storm")
	if not c.is_empty():
		if rw._smoke:
			rw._smoke.call("fast_forward", 8.0, 0.6)
		var mid := MissionPlaces.mean([c.near, c.far])
		var back := MissionPlaces.move(data, mid, MissionPlaces.turn(mid, MissionPlaces.toward(c.near, c.far), 90.0), 30.0)
		_look_at(back, mid, 55.0)
		await _capture("bridge")
		print("[test] t=%6.1f linked: %d waypoints" % [t, MissionPlaces.linked(data, c.near, c.far, c.far_pts, c.wait).size()])
	get_tree().quit()


## The camera above `from`, looking toward `to` (snapped, for a capture).
func _look_at(from: Vector3, to: Vector3, alt: float) -> void:
	var cam: PlanetCamera = main.camera
	cam.locked = false
	cam.look_from(from, alt, MissionDirector.heading_toward(from, to), -18.0)
	cam.snap()

## The slope: Rootbind on the marker, again after a while if the roots aren't there yet.
func _play_bind(s: MissionStep) -> void:
	await _wait(_think)
	_look(rw.slope, 70.0)
	await _capture("slope", rw.slope, 70.0)
	while director.current == s and director.active:
		await _cast(&"rootbind", rw.slope)
		await _wait(22.0)
		print("[test] t=%6.1f slope roots %.2f of %.2f" % [t, rw.slope_roots(), RootsWind.SLOPE_ROOTS])


## The green wall: Wetland on the band, then on its barest point.
func _play_wall(s: MissionStep) -> void:
	await _wait(_think)
	var target: Vector3 = rw.wall.centre
	while director.current == s and director.active:
		await _cast(&"wetland", target)
		await _wait(20.0)
		print("[test] t=%6.1f marsh on %d of %d band points (need %d)" % [t, rw.wall_marshed(), (rw.wall.points as Array).size(), rw.wall_needed()])
		for p: Vector3 in rw.wall.points:
			if main.data.cover_at(p).r < RootsWind.WALL_MARSH:
				target = p
				break
	await _capture("wall", rw.wall.centre, 80.0)


## The storm: watch the fields, rain on them when they suffer (and sow again after, if it came to that).
func _play_storm(s: MissionStep) -> void:
	var shot := false
	var last_rain := -INF
	while director.current == s and director.active:
		await _wait(3.0)
		var k := rw.life_kept()
		print("[test] t=%6.1f storm %.0f%%, front at %.0f m of %.0f, strength %.2f; the fields keep %.0f%% of their life" % [t,
			rw.wind.progress() * 100.0, rw.wind.along, rw.wind.storm_to, rw.wind.strength, k * 100.0])
		for f: Dictionary in rw.fields:
			var cd: Vector3 = f.center
			var su := data.surface_at(cd)
			var cv := data.cover_at(cd)
			var off := rw.wind.heading_at(cd).cross(cd).dot(rw.wind.centre() - cd) * data.radius
			print("[test]   field: life %.2f ash %.2f soil %.2f marsh %.2f roots %.2f wet %.2f, exposure %.2f; %.0f m from the front's centre, %.0f m across its path" % [su.g, su.r, su.b, cv.r, cv.g,
				data.surface2_at(cd).g, AshWind.exposure_at(data, cd), MissionPlaces.dist(data, rw.wind.centre(), cd), off])
		if not shot and rw.wind.progress() > 0.45:
			shot = true
			await _capture("storm", rw.wind.centre(), 90.0)
		if not Shot.args.has("no-storm-rain") and k < (0.85 if not rw.wind.is_over() else RootsWind.KEEP_LIFE) and t - last_rain > 20.0:
			await _cast(&"rain", rw.fields_c)
			last_rain = t
			if rw.wind.is_over():
				await _wait(6.0)
				await _cast(&"seed", rw.fields_c)


## The bridge: Liora goes to the near shore and casts Rootbind on the water by the far side (again from the
## bridge's end when one isn't enough).
func _play_bridge(s: MissionStep) -> void:
	await _wait(_think)
	var c := rw.cross
	await _capture("far_shore", MissionPlaces.mean([c.near, c.far]), 90.0)
	var from: Vector3 = c.near
	while director.current == s and director.active:
		var target := MissionPlaces.move(main.data, c.far, MissionPlaces.toward(c.far, from), 1.5)
		if MissionPlaces.dist(main.data, from, target) > 38.0:
			target = MissionPlaces.move(main.data, from, MissionPlaces.toward(from, c.far), 36.0)
		print("[test] t=%6.1f bridge from %.0f m to %.0f m out (gap %.0f m)" % [t, 0.0, MissionPlaces.dist(main.data, from, target), c.gap_m])
		await _cast(&"rootbind", target)
		await _wait(18.0)
		if director.current != s:
			break
		# Walk out to the end of what has grown, and go on from there.
		var end := from
		for k in 40:
			var p := MissionPlaces.move(main.data, from, MissionPlaces.toward(from, c.far), k * 1.0)
			if main.data.height_at(p) > 0.3:
				end = p
			else:
				break
		if MissionPlaces.dist(main.data, end, from) > 3.0:
			main.heroine.call("walk_to", end, true)
			from = end
			await _wait(10.0)
	await _capture("bridge", MissionPlaces.mean([c.near, c.far]), 70.0)


## Build Here: on open ground near the village (a few tries round it, as a player would).
func _play_totem(s: MissionStep) -> void:
	await _wait(_think)
	var c: Vector3 = (main.village.get("center") as Vector3).normalized()
	var k := 0
	while director.current == s and director.active and k < 12:
		var spot := MissionPlaces.move(main.data, c, MissionPlaces.turn(c, MissionPlaces.toward(c, rw.fields_c), 180.0 + k * 50.0), 30.0 + (k % 3) * 6.0)
		await _cast(&"totem_build", spot)
		await _wait(6.0)
		k += 1


## Points the camera where a player would be looking (eased).
func _look(dir: Vector3, alt: float) -> void:
	var cam: PlanetCamera = main.camera
	if cam.locked:
		return
	var c: Vector3 = (main.village.get("center") as Vector3).normalized() if main.village else main.oasis_dir
	var head := MissionDirector.heading_toward(c, dir) if c.angle_to(dir) > 0.01 else cam.heading
	cam.look_from(dir, alt, head, -10.0)


## --hero-m2 (with --realtime, --mission=2 --mission-from=bridge): the bridge and Nahla's arrival as composed stills, no HUD.
func _hero_m2() -> void:
	while not (director.current and director.current.id == &"walk_in" and director.active):
		await _wait(0.5)
	main.caster.set("enabled", false)
	GameUI.set_hud_visible(false)
	for n in get_tree().get_nodes_in_group(&"hud"):
		(n as CanvasItem).visible = false
	var c: Dictionary = rw.cross
	var tribe: Node = main.get("tribe")
	var mid := MissionPlaces.mean([c.near, c.far])
	var side := MissionPlaces.turn(mid, MissionPlaces.toward(c.near, c.far), 90.0)
	if side.dot(main.sky.sun_dir) < 0.0:
		side = -side
	var cam: PlanetCamera = main.camera
	cam.locked = true
	var r := data.radius
	var ground := func(d: Vector3) -> float: return maxf(data.height_at(d.normalized()), 0.0)
	var look := func(pos: Vector3, tgt: Vector3, fov: float) -> void:
		cam.look_from(tgt.normalized(), maxf(pos.length() - r, 1.0), cam.heading, 0.0)
		cam.snap()
		cam.global_transform = Transform3D(Basis.looking_at(tgt - pos, pos.normalized()), pos)
		cam.fov = fov
	var shot := func(moment: String) -> void:
		for i in 4:
			await RenderingServer.frame_post_draw
		_live_save(moment)
	var nahla := func() -> Vector3:
		var p: Vector3 = tribe.call("newcomer_pos", 0)
		return p.normalized() if p != Vector3.ZERO else Vector3.ZERO
	# The bridge from the side, the sun behind the camera, as they walk over it.
	var t0 := t
	var prev: Vector3 = nahla.call()
	var closest := INF
	while t - t0 < 85.0:
		await get_tree().process_frame
		var at := MissionPlaces.move(data, mid, side, 21.0)
		look.call(at * (r + 7.5), mid * (r + 0.6), 44.0)
		var away: float = (nahla.call() as Vector3).angle_to(mid) * r
		closest = minf(closest, away)
		if away < 2.5 or away > closest + 0.8:  # (as near the bridge's middle as her path comes)
			await shot.call("hero_bridge")
			break
	# Nahla on the home shore: from just in front of her, her people behind her and the water beyond.
	var snapped := 0
	var last := t
	var heading := Vector3.ZERO
	prev = nahla.call()
	while t - t0 < 160.0 and snapped < 4:
		await RenderingServer.frame_pre_draw  # (after the camera has placed itself)
		var dir: Vector3 = nahla.call()
		if dir == Vector3.ZERO:
			continue
		if dir.angle_to(prev) * r > 0.2:
			heading = (dir - prev).normalized()
			prev = dir
		if heading == Vector3.ZERO or dir.angle_to((main.village.get("center") as Vector3).normalized()) * r > 52.0:
			continue
		var across := heading.cross(dir).normalized()
		var at := (dir + (heading * 3.7 + across * 1.1) / r).normalized()
		var h: float = ground.call(dir)
		var tgt := dir * (r + h + 0.95)
		look.call(at * (r + maxf(h + 1.3, float(ground.call(at)) + 0.6)), tgt, 38.0)
		if t - last > 5.0:
			last = t
			await shot.call("hero_nahla_%d" % snapped)
			snapped += 1
	get_tree().quit()


## Saves a frame of the 3D view with the UI (only with --shot): the world holds still meanwhile.
func _capture(moment: String, focus := Vector3.ZERO, alt := 0.0) -> void:
	if not Shot.active():
		return
	if Shot.args.has("realtime"):
		await _capture_live(moment, focus, alt)
		return
	var vp := Shot.get("_vp") as SubViewport
	var cam: PlanetCamera = main.camera
	if focus != Vector3.ZERO and not cam.locked:
		_look(focus, alt)
		cam.snap()
	var scale := Engine.time_scale
	Engine.time_scale = 0.02
	main.world.paused = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	for i in int(Shot.arg("capture-frames", "10")):
		await RenderingServer.frame_post_draw
	var path := String(Shot.arg("shot"))
	if not path.is_absolute_path():
		path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	path = "%s_%d_%s.jpg" % [path, _shots, moment]
	_shots += 1
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	vp.get_texture().get_image().save_jpg(path, 0.88)
	print("[test] t=%6.1f captured %s" % [t, path])
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	main.world.paused = false
	Engine.time_scale = scale


## --realtime: the world never stops for a picture, and the frame times are reported every 20 s.
func _capture_live(moment: String, focus: Vector3, alt: float) -> void:
	var cam: PlanetCamera = main.camera
	if focus != Vector3.ZERO and not cam.locked:
		_look(focus, alt)
		cam.snap()
		for i in int(Shot.arg("capture-frames", "10")):
			await RenderingServer.frame_post_draw
	_live_save(moment)


func _live_save(moment: String) -> void:
	var path := String(Shot.arg("shot"))
	if not path.is_absolute_path():
		path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	path = "%s_%03d_%s.jpg" % [path, _shots, moment]
	_shots += 1
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := (Shot.get("_vp") as SubViewport).get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	img.save_jpg(path, 0.88)
	print("[test] t=%6.1f captured %s" % [t, path.get_file()])


func _realtime_stats() -> void:
	var every := float(Shot.arg("shot-every", "15"))
	var next_shot := every
	RenderingServer.viewport_set_measure_render_time((Shot.get("_vp") as SubViewport).get_viewport_rid(), true)
	while true:
		await _wait(5.0)
		var recs := Perf.recent(300)
		var fs: Array = []
		var gpu := 0.0
		var proc := 0.0
		for r in recs:
			fs.append(r.frame)
			proc += r.process
		fs.sort()
		gpu = RenderingServer.viewport_get_measured_render_time_gpu((Shot.get("_vp") as SubViewport).get_viewport_rid())
		if not fs.is_empty():
			print("[perf] t=%6.1f frame p50 %.1f ms, p95 %.1f, max %.1f; gpu %.1f; process %.1f; alt %.0f, step %s" % [t, fs[fs.size() / 2],
				fs[int(fs.size() * 0.95)], fs[-1], gpu, proc / fs.size(), main.camera.altitude,
				director.current.id if director and director.current else &"-"])
		if t >= next_shot and director:
			next_shot = t + every
			_live_save("t%d" % int(t))
