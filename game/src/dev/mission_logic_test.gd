extends Node
## M8 missions: headless logic checks, no GPU (docs/story.md, Missions 1 and 2).
##   godot --headless res://scenes/dev/mission_logic_test.tscn [-- --world=user://world_cache/world_X.bin]
## 1. The ash wind's rules (AshWind.exposure / apply_second: the same rule as brush.glsl's ASH_WIND).
## 2. The front: its travel angle, movement and states, strength lost crossing a marsh.
## 3. Places on synthetic worlds (PlanetData's CPU copy painted by hand): the Pale Reach, the slope, the marsh band,
##    the crossing (an island in reach; a far shore when the island is too far; two casts; nothing), and linked()
##    before and after a root bridge. With --world, the places are also picked on a cached generated world.
## 4. The campaign with a stand-in Main (no village, tribe or sim): the First Rain chains into Mission 2 after the
##    breather; Mission 2 plays through with the world painted by hand; a save mid-mission continues at its step
##    with its places and spell locks.
## Prints PASS/FAIL per check and quits with the number of failures.

const R := 400.0
const HOME := Vector3(0, 0, 1)

var _fails := 0
var _checks := 0


func _ready() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("  %s %s" % ["PASS" if ok else "FAIL", what])


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	get_tree().create_timer(300.0, true, false, true).timeout.connect(func() -> void:
		print("mission_logic_test: FAIL (watchdog: stuck after 300 s)")
		get_tree().quit(99))
	_rules()
	_front()
	_places()
	if Shot.args.has("world"):
		_real_world(String(Shot.arg("world")))
	await _campaign()
	print("mission_logic_test: %d checks, %d failed, %.1f s: %s" % [_checks, _fails, (Time.get_ticks_msec() - t0) / 1000.0,
		"PASS" if _fails == 0 else "FAIL"])
	get_tree().quit(_fails)


# --- 1. The ash wind's rules -----------------------------------------------------------------------

func _rules() -> void:
	print("== the ash wind's rules")
	# A point under the front's core for about 14 game seconds = 100 simulated seconds at full strength.
	var secs := 100
	_check(is_equal_approx(AshWind.exposure(0.0, 0.15, 0.0, 0.0, 0.0, 3.0), 1.0), "dry, bare, unrooted land is fully exposed")
	_check(AshWind.exposure(0.3, 0.97, 0.0, 0.0, 0.0, 3.0) == 0.0, "rain-soaked soil is sheltered")
	_check(AshWind.exposure(0.3, 0.2, 0.8, 0.0, 0.0, 3.0) == 0.0, "marsh is sheltered")
	_check(AshWind.exposure(0.3, 0.2, 0.0, 0.9, 0.0, 3.0) == 0.0, "soil bound with Rootbind is sheltered")
	_check(is_equal_approx(AshWind.exposure(0.8, 0.5, 0.0, 0.5, 0.0, 3.0), 1.0), "the half-strength roots old growth grows itself shelter nothing")
	_check(AshWind.exposure(0.3, 0.2, 0.0, 0.0, 0.05, 3.0) == 0.0, "running or standing water is sheltered")
	_check(AshWind.exposure(0.0, 0.1, 0.0, 0.0, 0.0, -2.0) == 0.0, "the sea takes no ash")
	var damp := AshWind.exposure(0.3, 0.84, 0.0, 0.0, 0.0, 3.0)
	_check(damp > 0.2 and damp < 0.8, "very wet soil is half sheltered (%.2f)" % damp)
	_check(is_equal_approx(AshWind.exposure(0.3, 0.7, 0.0, 0.0, 0.0, 3.0), 1.0), "ordinary damp soil shelters nothing")
	# A full pass over bare ash land, a seedling bed, a grove, a marsh.
	var bare := _pass(0.2, 0.0, 0.15, 0.0, 0.0, secs)
	_check(bare.ash > 0.55, "bare land takes ash again (0.20 -> %.2f)" % bare.ash)
	var seedlings := _pass(0.1, 0.5, 0.3, 0.0, 0.0, secs)
	_check(seedlings.life < 0.5 * 0.5, "exposed seedlings wilt (0.50 -> %.2f)" % seedlings.life)
	var old_pass := _pass(0.1, 0.95, 0.7, 0.0, 0.5, secs)
	_check(old_pass.life < 0.95 * 0.6, "an unbroken front takes old growth past the 60%% the fields must keep (0.95 -> %.2f)" % old_pass.life)
	var old_broken := _pass(0.1, 0.95, 0.7, 0.0, 0.5, secs, float(SpellPhysics.ASH_WIND.min_strength))
	_check(old_broken.life > 0.95 * 0.6 and old_broken.life < 0.95 * 0.9, "broken on a marsh, it hurts but they keep over 60%% (0.95 -> %.2f)" % old_broken.life)
	var bound := _pass(0.1, 0.95, 0.5, 0.0, 0.9, secs)
	_check(bound.life > 0.94, "growth on bound soil doesn't notice (0.95 -> %.2f)" % bound.life)
	var marsh := _pass(0.1, 0.4, 0.95, 0.9, 0.0, secs)
	_check(marsh.ash == 0.1 and marsh.life == 0.4, "a marsh is untouched")
	var weak := _pass(0.1, 0.5, 0.3, 0.0, 0.0, secs, 0.3)
	_check(weak.life > seedlings.life + 0.1, "a broken front (30%%) hurts far less (0.50 -> %.2f)" % weak.life)


func _pass(ash: float, life: float, moisture: float, marsh: float, roots: float, secs: int, strength := 1.0) -> Dictionary:
	var s := {ash = ash, life = life, moisture = moisture}
	for i in secs:
		s = AshWind.apply_second(s.ash, s.life, s.moisture, marsh, roots, 0.0, 3.0, strength)
	return s


# --- 2. The front ----------------------------------------------------------------------------------

func _front() -> void:
	print("== the front")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var worst := 0.0
	for i in 20:
		var c := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		var fwd := MissionPlaces.turn(c, MissionPlaces.toward(c, Vector3.UP if absf(c.y) < 0.9 else Vector3.RIGHT), rng.randf() * 360.0)
		var a := AshWind.travel_angle(c, fwd)
		var f := AshWind.frame(c)
		worst = maxf(worst, (f[0] * cos(a) + f[1] * sin(a)).distance_to(fwd))
	_check(worst < 1e-4, "the brush's travel angle round-trips (worst %.6f)" % worst)
	var p := _world(&"island")
	var reach := _at(140.0, 0.0)
	var w := AshWind.new()
	w.headless = true
	w.setup(p, null, reach, HOME, 32.0)
	_check(absf(w.target_m() - MissionPlaces.dist(p, reach, HOME)) < 0.5, "the path runs from the Pale Reach over the fields (%.0f m)" % w.target_m())
	_check(w.heading_at(reach).dot(MissionPlaces.toward(reach, HOME)) > 0.99, "the front moves toward the fields")
	w.gather(0.0)
	_check(w.state == &"gathering" and w.strength == 0.0, "gathering: dust on the horizon, no ash")
	var to := w.target_m() + 32.0
	w.speed = to / 90.0
	var broke := [false]
	w.weakened.connect(func(_s: float) -> void: broke[0] = true)
	var finished := [false]
	w.storm_finished.connect(func() -> void: finished[0] = true)
	# A marsh 40 m wide across the path, 30 m upwind of the fields.
	_cover_disc(p, _at(30.0, 0.0), 26.0, 0)
	w.start_storm(0.0, to)
	var t := 0.0
	var at_marsh := 1.0
	while w.state == &"storm" and t < 200.0:
		w.step(0.5)
		t += 0.5
		if w.along < w.target_m() - 80.0:  # (its leading edge reaches the marsh about 78 m out)
			at_marsh = w.strength
	_check(absf(t - 90.0) < 1.5, "the storm takes about 90 s (%.1f)" % t)
	_check(finished[0] and w.state == &"fading", "it ends and fades")
	_check(at_marsh > 0.99, "it keeps its strength over dead land and the sea (%.2f)" % at_marsh)
	_check(w.strength < 0.7 and w.strength >= float(SpellPhysics.ASH_WIND.min_strength) - 0.001 and broke[0],
		"the marsh breaks it (strength %.2f, lost %.2f)" % [w.strength, w.absorbed])
	for i in 30:
		w.step(0.5)
	_check(w.state == &"done" and w.strength == 0.0, "then it is gone")
	w.free()


# --- 3. Places -------------------------------------------------------------------------------------

func _places() -> void:
	print("== places on synthetic worlds")
	var p := _world(&"island")
	var r := MissionPlaces.pale_reach(p, HOME, Vector3.ZERO, 100.0)
	var east := MissionPlaces.toward(HOME, _at(1.0, 0.0))
	_check((r.heading as Vector3).dot(east) > 0.85, "the Pale Reach is the dead side (heading %.2f east, dead %.2f)" % [(r.heading as Vector3).dot(east), r.dead])
	var bias := MissionPlaces.pale_reach(p, HOME, _at(60.0, 0.0), 100.0)
	_check((bias.heading as Vector3).dot(east) > 0.85, "beyond the hill when the hill lies that way")
	var spots: Array = []
	for k in 6:
		spots.append(_at(4.0 * cos(k), 4.0 * sin(k)))
	var fields: Array = [{center = HOME, spots = spots}]
	var slope := MissionPlaces.slope_spot(p, fields, HOME, r.heading)
	var sd := MissionPlaces.dist(p, slope, HOME)
	_check(slope != Vector3.ZERO and sd >= 13.5 and sd <= 24.5, "the slope lies 14-24 m out (%.1f m)" % sd)
	_check(MissionPlaces.toward(HOME, slope).dot(r.heading) > 0.45, "on the windward side")
	var wall := MissionPlaces.wall_band(p, HOME, r.heading, slope)
	var wd := MissionPlaces.dist(p, wall.centre, HOME)
	_check(wd >= 25.0 and wd <= 45.0 and MissionPlaces.toward(HOME, wall.centre).dot(r.heading) > 0.85,
		"the marsh band stands across the wind's path %.0f m upwind" % wd)
	_check((wall.points as Array).size() >= 4 and MissionPlaces.dist(p, wall.centre, slope) >= 13.9, "it has room (%d points) and keeps clear of the slope" % (wall.points as Array).size())
	# The crossing.
	var c := MissionPlaces.crossing(p, HOME)
	_check(not c.is_empty() and c.kind == &"island", "an island within reach is chosen (%s)" % c.get("kind", "none"))
	if not c.is_empty():
		_check(absf(c.gap_m - 24.0) < 3.5 and c.casts == 1, "across about 24 m of water (%.1f m, %d cast)" % [c.gap_m, c.casts])
		_check(MissionPlaces.dist(p, c.near, _at(-90.0, 0.0)) < 6.0, "from the home shore facing it")
		_check(MissionPlaces.dist(p, c.wait, _at(-124.0, 0.0)) < 10.0 and p.height_at(c.wait) > 0.5, "they wait on the island")
		_check(MissionPlaces.linked(p, c.near, c.far, c.far_pts, c.wait).is_empty(), "not linked before a bridge")
		# A root bridge: half a metre over the water, 5 m wide, from shore to shore.
		_bridge(p, c.near, c.far)
		var path := MissionPlaces.linked(p, c.near, c.far, c.far_pts, c.wait)
		_check(not path.is_empty(), "linked once the bridge stands (%d waypoints)" % path.size())
		if not path.is_empty():
			_check(MissionPlaces.dist(p, path[0], c.wait) < 3.0 and MissionPlaces.dist(p, path[path.size() - 1], c.near) < 4.0,
				"the walk runs from where they wait to the home shore")
	p = _world(&"far")
	c = MissionPlaces.crossing(p, HOME)
	_check(not c.is_empty() and c.kind == &"far_shore" and absf(c.get("gap_m", 0.0) - 30.0) < 4.0 and c.casts == 1,
		"with the island out of reach, the nearest far shore across a strait (%s, %.1f m)" % [c.get("kind", "none"), c.get("gap_m", 0.0)])
	p = _world(&"two")
	c = MissionPlaces.crossing(p, HOME)
	_check(not c.is_empty() and c.kind == &"island" and c.casts == 2, "wider water: an island two bridges away (%s, %.1f m, %d casts)" % [
		c.get("kind", "none"), c.get("gap_m", 0.0), c.get("casts", 0)])
	p = _world(&"alone")
	_check(MissionPlaces.crossing(p, HOME).is_empty(), "no other land: nothing to cross to")


## Places on a cached generated world (user://world_cache/world_X.bin: the oases, then 6 faces of heights and surface).
func _real_world(path: String) -> void:
	print("== places on %s" % path)
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		_check(false, "the cached world opens")
		return
	var oases: Array = f.get_var()
	var p := PlanetData.new()
	for face in 6:
		p._heights.append(f.get_var())
		p._surface.append(f.get_var())
	var img := Image.create(PlanetData.FACE_SIZE, PlanetData.FACE_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for face in 6:
		p._surface2.append(img.get_data())
		p._cover.append(img.get_data())
	var o: Vector4 = oases[0]
	var home := Vector3(o.x, o.y, o.z).normalized()
	var t0 := Time.get_ticks_msec()
	var r := MissionPlaces.pale_reach(p, home, Vector3.ZERO, 100.0)
	var c := MissionPlaces.crossing(p, home)
	var ms := Time.get_ticks_msec() - t0
	print("  the oasis at h %.1f; the Pale Reach: dead %.2f, land %.0f%%" % [p.height_at(home), r.dead, r.land * 100.0])
	if c.is_empty():
		print("  no crossing within reach")
	else:
		print("  crossing: %s, %.1f m of water (%d cast), %.0f m from the oasis, %.0f m^2 of land over there; wait at h %.1f" % [
			c.kind, c.gap_m, c.casts, MissionPlaces.dist(p, c.near, home), c.area_m2, p.height_at(c.wait)])
	_check(ms < 4000, "picked in %d ms" % ms)
	_check(not c.is_empty(), "this world has water to cross")


# --- 4. The campaign --------------------------------------------------------------------------------

class FakeCaster extends Caster:
	func _ready() -> void:
		pass

	func _process(_delta: float) -> void:
		pass

	func _unhandled_input(_event: InputEvent) -> void:
		pass


class FakeMain extends Node:
	var data: PlanetData
	var caster: Caster
	var village: Node
	var tribe: Node
	var heroine: Node3D
	var site: Node3D
	var site_dir := Vector3.ZERO
	var sky: Object
	var camera: Object
	var world: Object
	var oasis_dir := Vector3.ZERO
	var title_mode := false
	var mission: Node


func _campaign() -> void:
	print("== the campaign (a stand-in world)")
	Engine.time_scale = 40.0
	var p := _world(&"island")
	var main := FakeMain.new()
	main.name = "FakeMain"
	main.data = p
	main.site_dir = HOME  # no village: the missions centre on this
	main.oasis_dir = HOME
	var caster := FakeCaster.new()
	caster.data = p
	caster.mana = 100.0
	main.caster = caster
	main.add_child(caster)
	add_child(main)
	# a. The First Rain chains into Mission 2 after the breather.
	Shot.args.erase("mission")
	var d := MissionDirector.new()
	main.add_child(d)
	main.mission = d
	var started: Array[StringName] = []
	d.mission_started.connect(func(id: StringName) -> void: started.append(id))
	d.start(main)
	await _until(func() -> bool: return d.complete_screen != null or started.size() > 1, 120.0)
	_check(d.mission_id == &"first_rain" and d.done_missions.has(&"first_rain"), "the First Rain completes (stand-in world)")
	_check(d.next_mission == &"roots_wind", "Roots Against the Wind follows it")
	var mid := d.save_state()
	_check(mid.mission == "roots_wind" and mid.step == "" and (mid.done as Array).has("first_rain"), "a save between them continues with Mission 2")
	_press_continue(d)
	await _until(func() -> bool: return started.size() > 1, 60.0)
	_check(started == [&"first_rain", &"roots_wind"], "after Continue and a breather, Mission 2 begins")
	_check(d.locked.has(&"rootbind") and d.locked.has(&"wetland") and d.locked.has(&"totem_build") and not d.locked.has(&"rain")
		and not d.locked.has(&"spring"),
		"its gifts sleep until their steps: %s" % [d.locked.keys()])
	d.chain = false
	d.queue_free()
	await get_tree().process_frame
	# b. Mission 2 played through, the world painted by hand.
	Shot.args["mission"] = "2"
	d = MissionDirector.new()
	main.add_child(d)
	main.mission = d
	var steps: Array[StringName] = []
	d.step_started.connect(func(id: StringName) -> void: steps.append(id))
	d.start(main)
	var rw := d.mission as RootsWind
	_check(rw != null and d.mission_id == &"roots_wind", "--mission=2 starts Roots Against the Wind")
	if rw == null:
		return
	_check(rw.wind != null and rw.wind.state == &"gathering", "the wind gathers on the horizon")
	await _until(func() -> bool: return _active(d, &"bind_slope"), 60.0)
	_check(not d.locked.has(&"rootbind"), "Rootbind wakes for the slope")
	caster.cast.emit(&"rootbind", rw.slope * R)
	_cover_disc(p, rw.slope, 12.0, 1)
	await _until(func() -> bool: return _active(d, &"green_wall"), 60.0)
	_check(_past(steps, &"bind_slope"), "a rooted slope completes the step")
	_check(not d.locked.has(&"wetland"), "Wetland wakes for the green wall")
	for q: Vector3 in rw.wall.points:
		_cover_disc(p, q, 5.0, 0)
	await _until(func() -> bool: return _active(d, &"hold_storm"), 60.0)
	_check(rw.wind.state == &"storm", "the storm comes")
	await _until(func() -> bool: return _active(d, &"bridge"), 200.0)
	_check(rw.wind.is_over() and _past(steps, &"hold_storm"), "the fields held through the storm")
	_check(steps.has(&"far_shore") and rw.cross.get("kind", &"") == &"island", "smoke on the island across the water")
	# Save mid-step, before the bridge.
	var saved := d.save_state()
	_check(saved.mission == "roots_wind" and saved.step == "bridge" and saved.data.cross.near == rw.cross.near
		and (saved.casts as Array).size() == 1, "a save keeps the mission, its step, its places and her casts")
	_bridge(p, rw.cross.near, rw.cross.far)
	await _until(func() -> bool: return _active(d, &"build_totem"), 120.0)
	_check(_past(steps, &"bridge") and _past(steps, &"walk_in"), "the bridge links the island, the wanderers walk over")
	_check(not d.locked.has(&"totem_build"), "Build Here wakes")
	caster.totem_placed.emit(&"build", HOME, 0)
	await _until(func() -> bool: return d.complete_screen != null, 200.0)
	_check(_past(steps, &"build_totem") and _past(steps, &"new_home") and steps.back() == &"celebration", "the totem, the home and the dusk")
	_check(d.done_missions.has(&"roots_wind") and d.next_mission == &"", "Mission 2 completes, the last so far")
	var ended := [false]
	d.campaign_completed.connect(func() -> void: ended[0] = true)
	_press_continue(d)
	await _until(func() -> bool: return ended[0], 30.0)
	_check(ended[0] and d.locked.is_empty(), "then every gift is free")
	var after := d.save_state()
	d.queue_free()
	await get_tree().process_frame
	# c. Continue the save from the bridge step: the same places, the same locks, no second storm.
	Shot.args.erase("mission")
	_world_into(p, &"island")
	var d2 := MissionDirector.new()
	main.add_child(d2)
	main.mission = d2
	var first := [&""]
	d2.step_started.connect(func(id: StringName) -> void:
		if first[0] == &"":
			first[0] = id)
	d2.load_state(saved)
	d2.start(main)
	var rw2 := d2.mission as RootsWind
	await _until(func() -> bool: return first[0] != &"", 20.0)
	_check(d2.mission_id == &"roots_wind" and first[0] == &"bridge", "Continue starts again at the bridge (%s)" % first[0])
	_check(rw2 != null and rw2.cross.get("near", Vector3.ZERO) == rw.cross.near and rw2.reach == rw.reach, "with the places it picked")
	_check(not d2.locked.has(&"rootbind") and not d2.locked.has(&"wetland") and d2.locked.has(&"totem_build") and d2.locked.has(&"volcano"),
		"and the gifts woken so far: %s" % [d2.locked.keys()])
	_check(rw2 != null and rw2.wind == null, "no second storm")
	_check(d2.casts.size() == 1 and d2.casts[0].id == &"rootbind", "her casts come back")
	d2.queue_free()
	await get_tree().process_frame
	# d. Every mission done: free play.
	var d3 := MissionDirector.new()
	main.add_child(d3)
	d3.load_state(after)
	d3.start(main)
	_check(d3.finished and d3.mission_id == &"" and d3.locked.is_empty(), "a journey past the last mission is free play")
	d3.queue_free()
	Engine.time_scale = 1.0
	main.queue_free()
	await get_tree().process_frame


func _active(d: MissionDirector, id: StringName) -> bool:
	return d.current != null and d.current.id == id and d.active


func _past(steps: Array[StringName], id: StringName) -> bool:
	var i := steps.find(id)
	return i >= 0 and i < steps.size() - 1


func _press_continue(d: MissionDirector) -> void:
	var scr: Object = d.complete_screen
	if scr == null:
		return
	if scr.has_method("_on_chosen"):
		scr.call("_on_chosen", &"continue")
	else:
		scr.emit_signal("continue_pressed")


## Waits until `cond` holds or `max_game` game seconds pass.
func _until(cond: Callable, max_game: float) -> void:
	var t := 0.0
	while not cond.call() and t < max_game:
		await get_tree().process_frame
		t += get_process_delta_time()


# --- Synthetic worlds --------------------------------------------------------------------------------

## The direction `x` m east and `y` m north of HOME (in its tangent plane).
func _at(x: float, y: float) -> Vector3:
	return (HOME + Vector3(x, y, 0.0) / R).normalized()


## A world of sea with land around HOME (a 90 m disc; a sector to the east is a dead plain, the rest alive) and:
## island: a 10 m island 24 m off the west shore; far: that island 55 m out and a far shore 30 m off the south;
## two: only the island, 50 m out; alone: nothing else.
func _world(kind: StringName) -> PlanetData:
	var p := PlanetData.new()
	var n := PlanetData.FACE_SIZE
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color8(120, 120, 110, 0))
	var surface := img.get_data()
	img.fill(Color(0, 0, 0, 0))
	var zero := img.get_data()
	for f in 6:
		var h := PackedFloat32Array()
		h.resize(n * n)
		h.fill(-6.0)
		p._heights.append(h)
		p._surface.append(surface.duplicate())
		p._surface2.append(zero.duplicate())
		p._cover.append(zero.duplicate())
	_world_into(p, kind)
	return p


func _world_into(p: PlanetData, kind: StringName) -> void:
	var island: Vector2 = {&"island": Vector2(-124, 0), &"far": Vector2(-155, 0), &"two": Vector2(-150, 0)}.get(kind, Vector2.INF)
	var h := p._heights[4]
	var su := p._surface[4]
	var cv := p._cover[4]
	var s2 := p._surface2[4]
	var cells := _cells(HOME, 200.0)
	var idx: PackedInt32Array = cells[0]
	for k in idx.size():
		var i := idx[k]
		var d: Vector3 = cells[1][k]
		var xy := Vector2(d.x, d.y) / d.z * R
		var dist: float = cells[2][k]
		var land := dist < 90.0 or (island != Vector2.INF and xy.distance_to(island) < 10.0) or (kind == &"far" and xy.y < -120.0)
		h[i] = 4.0 if land else -6.0
		var dead := land and dist < 90.0 and xy.x > 15.0 and absf(xy.y) < xy.x * 0.6  # a dead plain to the east
		su[i * 4] = 240 if dead else 50
		su[i * 4 + 1] = 0 if dead else 150
		su[i * 4 + 2] = 40 if dead else 120
		for j in 4:
			cv[i * 4 + j] = 0
			s2[i * 4 + j] = 0
	p._heights[4] = h
	p._surface[4] = su
	p._cover[4] = cv
	p._surface2[4] = s2


## Sets one cover channel (0 marsh, 1 roots) to full over a disc.
func _cover_disc(p: PlanetData, centre: Vector3, radius_m: float, channel: int) -> void:
	var cv := p._cover[4]
	var cells := _cells(centre, radius_m)
	for k in (cells[0] as PackedInt32Array).size():
		if cells[2][k] < radius_m:
			cv[cells[0][k] * 4 + channel] = 255
	p._cover[4] = cv


## A root bridge: half a metre over the water, 5 m wide, from shore to shore.
func _bridge(p: PlanetData, a: Vector3, b: Vector3) -> void:
	var h := p._heights[4]
	var cells := _cells(a.slerp(b, 0.5), MissionPlaces.dist(p, a, b) * 0.5 + 6.0)
	for k in (cells[0] as PackedInt32Array).size():
		var d: Vector3 = cells[1][k]
		var t := clampf((d - a).dot(b - a) / (b - a).length_squared(), 0.0, 1.0)
		var i: int = cells[0][k]
		if d.distance_to(a.slerp(b, t)) * R < 2.5 and h[i] < 0.5:
			h[i] = 0.5
	p._heights[4] = h


## The texels of face 4 within a square around `centre`: [indices, dirs, metres from the centre].
func _cells(centre: Vector3, radius_m: float) -> Array:
	var n := PlanetData.FACE_SIZE
	var st := PlanetData.face_st(centre)
	var span := int(ceil(radius_m / (PI * 0.5 * R / n))) + 2
	var cx := int(st.y * n)
	var cy := int(st.z * n)
	var idx := PackedInt32Array()
	var dirs: Array[Vector3] = []
	var dist := PackedFloat32Array()
	for y in range(maxi(cy - span, 0), mini(cy + span, n)):
		for x in range(maxi(cx - span, 0), mini(cx + span, n)):
			var d := PlanetData.cube_dir(4, (x + 0.5) / n, (y + 0.5) / n).normalized()
			idx.append(y * n + x)
			dirs.append(d)
			dist.append(d.angle_to(centre) * R)
	return [idx, dirs, dist]
