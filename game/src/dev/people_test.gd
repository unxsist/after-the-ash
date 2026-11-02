extends Node3D
## People harness (Milestone 6): the real Tribe (agents, needs, births, fading, building, reactions) on a
## stand-in planet and a stand-in village with the M6 contract (6 homes, a well, 2 fields, a granary,
## construction sites that take builder-seconds), run for many game days without rendering. Prints a
## day-by-day table and every toast, plea and life event.
##
##   godot --headless res://scenes/dev/people_test.tscn -- [--scenario=all|plenty|drought|rain|wipeout|react|save|names|bench]
##       [--days=N] [--people=25] [--dt=0.5] [--seed=S]
##
## Scenarios:
##   plenty   moist, green land and healthy fields: the tribe grows, asks for homes and builds them
##   drought  dry ground around the well and no rain (the fields watered from the granary's stores):
##            the wells run dry, warnings, pleas, then the weakest fade
##   rain     the drought, then rain from day 3.5 (every day and a half): the wells refill, the dying stops,
##            the first rain is danced in, and the tribe recovers
##   wipeout  dead land, no water, no food: everyone fades; wanderers walk in to Liora
##   react    reactions (miracle, watch, flee, rain), worship at dawn and dusk, and a call to prayer
##   save     save_state -> JSON -> load_state into a fresh tribe; compares the people
##   names    a sample of Bloom names
##   bench    CPU per frame for 25, 100 and 200 people
##   hud      what the info cluster's needs row shows for a thirsty, crowded tribe (GameUI.set_world_info)
##   real     the real Village on World 1's first oasis, from the generated-world cache (user://world_cache, made
##            by any planet run with the same XDG_DATA_HOME), and the tribe on it for --days (default 3): the well's
##            ground, the fields' fallback yield, homes. The generated ground, before the live sim moves water.
## HUD shot (renders, but no planet: cheap, no heavy lock needed):
##   godot --rendering-driver vulkan res://scenes/dev/people_test.tscn -- --hudshot[=dry|plenty] [--info-tip=water]
##       --shot=the working notes --shot-size=1280x720

const R := 400.0
const DAY := 480.0

var data: FakeData
var village: M6Village
var tribe: Tribe
## Stand-ins Tribe looks for on its parent (Main has them): Liora and the weather.
var heroine: Node3D
var weather: FakeWeather
var _hour := 9.0
var _log: Array[String] = []


func _ready() -> void:
	if Shot.args.has("hudshot"):
		Shot.hold()
		_hudshot.call_deferred()
		return
	_run.call_deferred()


func _run() -> void:
	var which := String(Shot.arg("scenario", "all"))
	var list := ["names", "plenty", "drought", "rain", "wipeout", "react", "save", "hud", "bench"] if which == "all" else [which]
	for s in list:
		match s:
			"names":
				_names()
			"plenty":
				await _scenario("plenty", int(Shot.arg("days", "12")), _world_plenty)
			"drought":
				await _scenario("drought", int(Shot.arg("days", "9")), _world_drought)
			"rain":
				await _scenario("rain", int(Shot.arg("days", "12")), _world_rain)
			"wipeout":
				await _scenario("wipeout", int(Shot.arg("days", "14")), _world_wipeout)
			"react":
				await _react()
			"save":
				await _save()
			"bench":
				await _bench()
			"hud":
				await _hud()
			"real":
				await _real()
	get_tree().quit()


# --- worlds ------------------------------------------------------------------------------------------

func _world_plenty(_d: float) -> void:
	data.life = 0.7
	data.moist = 0.55
	data.wet = 0.0
	village.field_health = 0.9


func _world_drought(_d: float) -> void:
	data.life = 0.15
	data.moist = 0.04
	data.wet = 0.0
	village.field_health = 0.55  # the terraces still give something


func _world_rain(d: float) -> void:
	_world_drought(d)
	if d >= 3.5:
		# a rain spell every day and a half: the ground is wet for a while, then damp, and life returns
		var since := fmod(d - 3.5, 1.5)
		data.wet = 1.0 if since < 0.12 else 0.0
		weather.rain = 0.8 if since < 0.12 else 0.0
		var heal := smoothstep(3.5, 7.0, d)
		data.moist = lerpf(0.04, 0.45, heal) + (0.3 if since < 0.4 else 0.0)
		data.life = lerpf(0.15, 0.6, heal)
		village.field_health = lerpf(0.55, 0.9, heal)


func _world_wipeout(d: float) -> void:
	if tribe.agent_count() == 0:
		_zero_seen = true
	if _zero_seen and tribe.agent_count() > 0:
		_world_plenty(d)  # once the wanderers come, the land turns kind again (Liora brought rain)
		return
	data.life = 0.02
	data.moist = 0.0
	data.wet = 0.0
	village.field_health = 0.0
	if d < 0.05:
		tribe.needs.store = minf(tribe.needs.store, 10.0)  # an empty granary from the start
		for s in tribe.needs.sources:
			s.level = minf(s.level, 3.0)


var _zero_seen := false


# --- the run -----------------------------------------------------------------------------------------

func _setup(seed_value: int, count: int) -> void:
	for c in get_children():
		c.free()
	data = FakeData.new()
	data.radius = R
	village = M6Village.new()
	add_child(village)
	village.build(data, Vector3(0.3, 0.8, 0.5).normalized())
	heroine = Node3D.new()
	heroine.name = "Heroine"
	add_child(heroine)
	weather = FakeWeather.new()
	tribe = Tribe.new()
	tribe.manual = true
	tribe.quiet = true
	add_child(tribe)
	tribe._rng.seed = seed_value
	_hour = 9.0
	tribe.set_hour(_hour)
	await tribe.setup(data, village, count)
	heroine.global_position = village.world_of(village.shrine_xy + Vector2(3, 0))
	_log.clear()
	tribe.announced.connect(func(t: String, k: StringName) -> void: _note("[%s] %s" % [k, t]))
	tribe.born.connect(func(p: Dictionary) -> void: _note("born: %s" % p.name); _row_bl[0] += 1)
	tribe.faded.connect(func(p: Dictionary) -> void: _note("faded: %s (%s, %s, age %.1f)" % [p.name, p.variant, p.cause, p.age]); _row_bl[1] += 1)
	village.site_changed.connect(_on_site)
	_zero_seen = false


func _note(t: String) -> void:
	_log.append("d%5.2f  %s" % [tribe.day, t])


func _on_site(s: Dictionary) -> void:
	_note(("built: %s #%d" if float(s.progress) >= 1.0 else "site begun: %s #%d") % [s.kind, s.id])


## Runs the tribe `days` game days, calling world(day) every step, printing a row per day.
func _scenario(name: String, days: int, world: Callable) -> void:
	await _setup(int(Shot.arg("seed", "11")), int(Shot.arg("people", "25")))
	var dt := float(Shot.arg("dt", "0.5"))
	print("\n=== %s: %d people, %d homes (%d places), %d days ===" % [name, tribe.agent_count(),
		village.pois_of(TribeDefs.Poi.HUT).size(), tribe.summary().capacity, days])
	print(" day | ppl ch el | +b -l | homes free | wells | food d | yield eats | mood | thirst hungry weak | sites | farm build | worship")
	_row(0)
	var steps_per_day := int(DAY / dt)
	var last_day := 0
	var t0 := Time.get_ticks_msec()
	for i in days * steps_per_day:
		var d := tribe.day
		world.call(d)
		_hour = fposmod(_hour + dt / DAY * 24.0, 24.0)
		tribe.set_hour(_hour)
		tribe.step(dt)
		_count_work()
		var day_now := int(tribe.day)
		if day_now != last_day:
			last_day = day_now
			_flush_log()
			_row(day_now)
		if i % 2000 == 0:
			await get_tree().process_frame
	_flush_log()
	var s := tribe.summary()
	print("--- %s done in %.1f s: %d people (%d born, %d faded), %d homes' places" % [name,
		(Time.get_ticks_msec() - t0) / 1000.0, s.people, s.births, s.losses, s.capacity])


var _work := [0, 0, 0]  # farmer-steps, builder-steps, steps
var _row_bl := [0, 0]  # births and losses since the last row


func _count_work() -> void:
	for a in tribe._agents:
		if a.state == Tribe.State.ACT:
			if a.clip == &"farm":
				_work[0] += 1
			elif a.on_arrive == &"build":
				_work[1] += 1
	_work[2] += 1


func _row(d: int) -> void:
	var farm: float = _work[0] / maxf(_work[2], 1.0)
	var build: float = _work[1] / maxf(_work[2], 1.0)
	_work = [0, 0, 0]
	var s := tribe.summary()
	var bl := _row_bl.duplicate()
	_row_bl = [0, 0]
	var w := 0.0
	for p in tribe.worshippers():
		w += float(p.strength)
	print("%4d | %3d %2d %2d | %2d %2d | %3d %4d | %4d%% | %5.1f | %5.1f %4.1f | %.2f | %6d %6d %4d | %5d | %4.1f %5.1f | %5.1f" % [d, s.people,
		s.children, s.elders, bl[0], bl[1], s.capacity, s.homes_free,
		roundi(float(s.water) * 100.0), s.food_days, s.yield, s.eats, s.mood, s.thirsty, s.hungry, s.weak, village.sites().size(), farm, build, w])


func _flush_log() -> void:
	for l in _log:
		print("        " + l)
	_log.clear()


# --- reactions and worship ---------------------------------------------------------------------------

func _react() -> void:
	await _setup(5, 40)
	_world_plenty(0)
	print("\n=== react: 40 people ===")
	_advance(0.5, 60.0)
	var c := village.world_of(Vector2(4, 2))
	tribe.react(&"miracle", c, 25.0)
	_advance(0.5, 1.0)
	print("miracle: %s" % _clips())
	_advance(0.5, 8.0)
	_set_hour(10.0)
	_advance(0.5, 30.0)
	tribe.react(&"watch", heroine.global_position, 40.0)
	_advance(0.5, 12.0)
	var watching := 0
	for a in tribe._agents:
		if a.on_arrive == &"watch":
			watching += 1
	print("watch: %d drift over to watch Liora" % watching)
	_advance(0.5, 30.0)
	tribe.react(&"flee", c, 15.0)
	_advance(0.5, 0.5)
	var running := 0
	for a in tribe._agents:
		if a.running:
			running += 1
	print("flee: %d run (%s)" % [running, _clips()])
	_advance(0.5, 20.0)
	tribe._dry_days = 1.0  # after a drought
	tribe.react(&"rain", c, 80.0)
	_advance(0.5, 1.0)
	print("rain after a drought: %s" % _clips())
	_advance(0.5, 45.0)
	tribe.react(&"rain", c, 80.0)
	_advance(0.5, 1.0)
	print("rain again: %s" % _clips())
	# (a game hour is 20 real seconds: sample each part of the day a little after it starts)
	for h in [5.6, 12.1, 18.2]:
		_set_hour(h)
		_advance(0.5, 28.0)
		var ws := tribe.worshippers()
		var tot := 0.0
		for w in ws:
			tot += float(w.strength)
		print("worship at %05.2f h: %d worshipping, strength %.1f  %s" % [h, ws.size(), tot, _clips()])
	# Liora far away, then beside the shrine
	_set_hour(5.6)
	_advance(0.5, 28.0)
	heroine.global_position = village.world_of(Vector2(200, 200))
	_advance(0.5, 1.0)
	var far := _strength()
	heroine.global_position = village.world_of(village.shrine_xy + Vector2(2, 0))
	_advance(0.5, 1.0)
	print("dawn prayer: strength %.1f with Liora far, %.1f with Liora at the shrine" % [far, _strength()])
	var totem := village.add_totem(&"prayer", village.dir_of(Vector2(-14, 10)))
	village.pois_changed()
	_set_hour(12.5)
	_advance(0.5, 4.0)
	var before := _strength()
	tribe.call_to_prayer(village.world_of(Vector2(-14, 10)), 90.0)
	_advance(0.5, 40.0)
	var at_totem := 0
	for a in tribe._agents:
		if a.on_arrive == &"call" and a.state == Tribe.State.ACT:
			at_totem += 1
	print("call to prayer at the totem (poi %d): %d kneel, strength %.1f -> %.1f; farmers now %d" % [totem, at_totem,
		before, _strength(), _farmers()])
	_advance(0.5, 120.0)
	print("after the call: %s, farmers %d" % [_clips(), _farmers()])


func _advance(dt: float, seconds: float) -> void:
	for i in int(seconds / dt):
		_hour = fposmod(_hour + dt / DAY * 24.0, 24.0)
		tribe.set_hour(_hour)
		tribe.step(dt)


func _set_hour(h: float) -> void:
	_hour = h
	tribe._hour_seen = -1.0  # a jump: no game time passes
	tribe.set_hour(h)


func _strength() -> float:
	tribe._worship_t = -1.0
	var tot := 0.0
	for w in tribe.worshippers():
		tot += float(w.strength)
	return tot


func _farmers() -> int:
	var n := 0
	for a in tribe._agents:
		if a.state == Tribe.State.ACT and a.clip == &"farm":
			n += 1
	return n


func _clips() -> String:
	var s := {}
	for a in tribe._agents:
		var k := String(a.clip) if a.state == Tribe.State.ACT else ("walk" if a.state == Tribe.State.WALK else "inside")
		s[k] = s.get(k, 0) + 1
	return str(s)


# --- save and load -----------------------------------------------------------------------------------

func _save() -> void:
	await _setup(3, 30)
	_world_drought(0)
	print("\n=== save: 30 people, a dry day and a half ===")
	_advance(0.5, DAY * 1.5)
	var d := tribe.save_state()
	var text := JSON.stringify(d)
	var before := tribe.people()
	var stores := [tribe.needs.store, tribe.needs.water_fraction(), tribe.day]
	var back: Dictionary = JSON.parse_string(text)
	# a fresh tribe in the same village, loaded from the save
	tribe.queue_free()
	await get_tree().process_frame
	var t2 := Tribe.new()
	t2.manual = true
	t2.quiet = true
	add_child(t2)
	t2.set_hour(_hour)
	await t2.setup(data, village, 25)
	t2.load_state(back)
	var after := t2.people()
	var same := before.size() == after.size()
	var diffs := 0
	for i in mini(before.size(), after.size()):
		var a: Dictionary = before[i]
		var b: Dictionary = after[i]
		if a.name != b.name or a.variant != b.variant or absf(a.age - b.age) > 0.01 or absf(a.water - b.water) > 0.01 \
				or absf(a.food - b.food) > 0.01 or (a.home >= 0) != (b.home >= 0):
			diffs += 1
	print("save: %d bytes of JSON; %d people before, %d after, %d differ; store %.1f -> %.1f, wells %.2f -> %.2f, day %.2f -> %.2f" % [
		text.length(), before.size(), after.size(), diffs, stores[0], t2.needs.store, stores[1], t2.needs.water_fraction(),
		stores[2], t2.day])
	print("save: %s" % ("PASS" if same and diffs == 0 else "FAIL"))
	print("save: e.g. %s" % [after.slice(0, 3).map(func(p: Dictionary) -> String: return "%s (%s, %.1f d)" % [p.called, p.variant, p.age])])
	tribe = t2


# --- the real village -------------------------------------------------------------------------------

func _real() -> void:
	var files := DirAccess.get_files_at("user://world_cache/")
	if files.is_empty():
		print("real: no world cache in user://world_cache/ (run main.tscn once with this XDG_DATA_HOME)")
		return
	var f := FileAccess.open_compressed("user://world_cache/" + files[0], FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	var pd := PlanetData.new()
	for v in f.get_var():
		pd.oases.append(v)
	for face in 6:
		pd._heights.append(f.get_var())
		pd._surface.append(f.get_var())
	for c in get_children():
		c.free()
	var o := pd.oases[0]
	var v := Village.new()
	add_child(v)
	v.build(pd, Vector3(o.x, o.y, o.z), 60.0, null)
	heroine = Node3D.new()
	add_child(heroine)
	weather = FakeWeather.new()
	tribe = Tribe.new()
	tribe.manual = true
	tribe.quiet = true
	add_child(tribe)
	_hour = 10.0
	tribe.set_hour(_hour)
	await tribe.setup(pd, v, int(Shot.arg("people", "25")))
	var shrines: Array = v.pois_of(TribeDefs.Poi.SHRINE)
	if not shrines.is_empty():
		heroine.global_position = shrines[0].pos
	var counts := {}
	for p in v.pois:
		var k: String = TribeDefs.Poi.keys()[p.type]
		counts[k] = counts.get(k, 0) + 1
	print("\n=== real: World 1, oasis 0, the real village ===\nreal: places %s" % counts)
	print("real: homes %d places for %d people; granary place %s; village field_yield() %.1f" % [tribe.summary().capacity,
		tribe.agent_count(), tribe._granary >= 0, v.field_yield()])
	_log.clear()
	tribe.announced.connect(func(t: String, k: StringName) -> void: _note("[%s] %s" % [k, t]))
	tribe.faded.connect(func(p: Dictionary) -> void: _note("faded: %s (%s)" % [p.name, p.cause]))
	var dt := float(Shot.arg("dt", "0.5"))
	var days := int(Shot.arg("days", "3"))
	for i in int(days * DAY / dt):
		_hour = fposmod(_hour + dt / DAY * 24.0, 24.0)
		tribe.set_hour(_hour)
		tribe.step(dt)
		if i % int(DAY / dt / 4) == 0:
			_flush_log()
			tribe._debug_print()
	_flush_log()
	tribe._debug_print()


# --- the HUD -----------------------------------------------------------------------------------------

func _hud() -> void:
	await _setup(4, 28)
	_world_drought(0)
	print("\n=== hud: 28 people, two dry days ===")
	_advance(0.5, DAY * 2.2)
	var info := {hour = _hour, season = 0.3, people = tribe.agent_count(), life = 0.2, mana = 10.0, mana_max = 100.0}
	info.merge(tribe.summary(), true)
	GameUI.set_world_info(info)
	await get_tree().process_frame
	var cl: Control = GameUI._info
	print("hud: water %s (ember %s), food %s (ember %s), homes %s (ember %s), row shown %s" % [cl._water.text,
		cl._water.get_meta(&"warn", false), cl._food.text, cl._food.get_meta(&"warn", false), cl._homes.text,
		cl._homes.get_meta(&"warn", false), cl._needs_row.visible])
	for k in [&"people", &"water", &"food", &"homes"]:
		cl._show_tip(k)
		print("hud: tip %s: %s" % [k, cl._tip_label.text.replace("\n", " / ")])
	cl._show_tip(&"")


## The info cluster over a village screenshot, fed by a tribe that lived a while (dry: two days of drought).
func _hudshot() -> void:
	var bg := CanvasLayer.new()
	bg.layer = 0
	Shot.ui_parent().add_child(bg)
	var img := Image.load_from_file(ProjectSettings.globalize_path("res://").path_join("../the working notes"))
	var rect := TextureRect.new()
	rect.texture = ImageTexture.create_from_image(img)
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.add_child(rect)
	var dry := String(Shot.arg("hudshot", "dry")) != "plenty"
	await _setup(4, 28)
	if dry:
		_world_drought(0)
		_advance(0.5, DAY * 2.6)
	else:
		_world_plenty(0)
		_advance(0.5, DAY * 3.0)
	var cam := Camera3D.new()
	cam.position = Vector3(0, -3000, 0)
	add_child(cam)
	cam.current = true
	var info := {hour = 15.5, season = 0.3, people = tribe.agent_count(), life = 0.18 if dry else 0.42, mana = 30.0, mana_max = 100.0}
	info.merge(tribe.summary(), true)
	GameUI.set_world_info(info)
	GameUI.notify("The wells are dry" if dry else "A child is born: Tamsu", &"warning" if dry else &"success")
	await get_tree().process_frame
	if Shot.args.has("info-tip"):
		(GameUI.get("_info") as Node).call("_show_tip", StringName(Shot.arg("info-tip", "water")))
	LoadingScreen.finish()
	if LoadingScreen.is_covering():
		await LoadingScreen.faded_out
	Shot.release()


# --- names and performance ---------------------------------------------------------------------------

func _names() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var taken := {}
	var f := []
	var m := []
	for i in 24:
		var n := BloomNames.make(rng, &"f", taken)
		taken[n] = true
		f.append(n)
		n = BloomNames.make(rng, &"m", taken)
		taken[n] = true
		m.append(n)
	print("\n=== names ===\nwomen: %s\nmen:   %s" % [", ".join(f), ", ".join(m)])
	for i in 300:
		taken[BloomNames.make(rng, &"", taken)] = true
	print("348 people, %d distinct names" % taken.size())


func _bench() -> void:
	print("\n=== bench (CPU per 60 fps frame: step + crowd upload) ===")
	for n in [25, 100, 200]:
		await _setup(9, n)
		_world_plenty(0)
		_advance(0.5, 120.0)
		var cpu := _cpu_ns()
		var worst := 0
		for i in 600:
			var c0 := _cpu_ns()
			_hour = fposmod(_hour + 1.0 / 60.0 / DAY * 24.0, 24.0)
			tribe.set_hour(_hour)
			tribe.step(1.0 / 60.0)
			tribe.crowd.flush()
			worst = maxi(worst, _cpu_ns() - c0)
		print("bench: %3d people  %.3f ms per frame (worst %.2f)" % [n, (_cpu_ns() - cpu) / 1e6 / 600.0, worst / 1e6])


static func _cpu_ns() -> int:
	var f := FileAccess.open("/proc/thread-self/schedstat", FileAccess.READ)
	return int(f.get_line().split(" ")[0]) if f else 0


# --- stand-ins ---------------------------------------------------------------------------------------

## A planet whose ground is whatever the scenario says.
class FakeData extends PlanetData:
	var life := 0.6
	var moist := 0.5
	var wet := 0.0

	func is_ready() -> bool:
		return true

	func height_at(dir: Vector3) -> float:
		return 3.0 + 1.5 * sin(dir.x * 40.0) * cos(dir.z * 30.0)

	func surface_at(_dir: Vector3) -> Color:
		return Color(0.1, life, maxf(moist, wet * 0.8), 0.0)

	func surface2_at(_dir: Vector3) -> Color:
		return Color(0.0, wet, 0.0, 0.0)


class FakeWeather extends RefCounted:
	var rain := 0.0

	func rain_at(_dir: Vector3) -> float:
		return rain


## The village growth contract (the plan of milestone 6) on a flat little village: 6 homes of 4 around a
## fire, the shrine, a well, two fields of three spots, a granary, a woodpile, a grove edge and paths.
## Sites take SITE_WORK builder-seconds; a finished home adds a HUT, a finished field three FIELD spots.
class M6Village extends Node3D:
	signal built
	signal home_built(poi_index: int)
	signal field_built(poi_index: int)
	signal site_changed(site: Dictionary)

	const SITE_WORK := {&"home": 900.0, &"field": 600.0}
	const FIELD_YIELD := 14.0  # rations per game day from one field at full health

	var pois: Array[Dictionary] = []
	var buildings: Array[Dictionary] = []
	var data: PlanetData
	var center := Vector3.UP
	var shrine_xy := Vector2.ZERO
	var field_health := 0.8
	var _e1 := Vector3.RIGHT
	var _e2 := Vector3.FORWARD
	var _sites: Array[Dictionary] = []
	var _next_id := 1
	var _homes := 0
	var _fields := 0

	func build(p_data: PlanetData, c: Vector3) -> void:
		data = p_data
		center = c
		_e1 = center.cross(Vector3.UP).normalized()
		_e2 = center.cross(_e1)
		_add(TribeDefs.Poi.FIRE, Vector2.ZERO, Vector2.RIGHT, 40)
		for i in 6:
			_add_home()
		for i in 10:
			var a := TAU * (i + 0.5) / 10.0
			_add(TribeDefs.Poi.PATH, Vector2.from_angle(a) * 11.0, Vector2.from_angle(a), 0)
		shrine_xy = Vector2(-9, 12)
		_add(TribeDefs.Poi.SHRINE, shrine_xy, Vector2(0.6, -0.8), 10)
		_add(TribeDefs.Poi.WATER, Vector2(10, -7), Vector2(-1, 0.6), 2)
		_add_field()
		_add_field()
		_add(TribeDefs.Poi.GRANARY, Vector2(16, 6), Vector2(-1, 0), 2)
		_add(TribeDefs.Poi.WOODPILE, Vector2(-14, -10), Vector2(1, 0.7), 2)
		_add(TribeDefs.Poi.GROVE, Vector2(-24, -16), Vector2(1, 0.6), 2)
		built.emit.call_deferred()

	func pois_of(type: int) -> Array:
		return pois.filter(func(p: Dictionary) -> bool: return p.type == type)

	func capacity() -> int:
		var n := 0
		for p in pois:
			if p.type == TribeDefs.Poi.HUT:
				n += int(p.capacity)
		return n

	func homes_free(occupied: int) -> int:
		return capacity() - occupied

	func begin_site(kind: StringName, _near := Vector3.ZERO) -> int:
		var xy: Vector2
		if kind == &"home":
			xy = _home_spot(_homes + _count(&"home"))
		else:
			xy = _field_spot(_fields + _count(&"field"))
		var s := {id = _next_id, kind = kind, pos = world_of(xy), stage = 0, progress = 0.0}
		_next_id += 1
		_sites.append(s)
		site_changed.emit(s)
		return s.id

	func sites() -> Array:
		return _sites.duplicate()

	func work_site(id: int, amount: float) -> void:
		for s in _sites:
			if s.id != id:
				continue
			s.progress = minf(float(s.progress) + amount / float(SITE_WORK[s.kind]), 1.0)
			s.stage = int(s.progress * 3.99)
			if s.progress >= 1.0:
				_sites.erase(s)
				site_changed.emit(s)
				if s.kind == &"home":
					home_built.emit(_add_home())
				else:
					field_built.emit(_add_field())
			return

	func add_totem(kind: StringName, dir: Vector3) -> int:
		var xy := Vector2(dir.dot(_e1), dir.dot(_e2)) * data.radius / maxf(dir.dot(center), 0.2)
		_add(TribeDefs.Poi.TOTEM, xy, -xy.normalized(), 4, {kind = kind})
		return pois.size() - 1

	## (tests) a totem was placed: the tribe re-reads the places on its own within 2 s.
	func pois_changed() -> void:
		pass

	func field_yield() -> float:
		return FIELD_YIELD * _fields * field_health

	func dir_of(xy: Vector2) -> Vector3:
		return (center + (_e1 * xy.x + _e2 * xy.y) / data.radius).normalized()

	func world_of(xy: Vector2) -> Vector3:
		var d := dir_of(xy)
		return d * (data.radius + data.height_at(d))

	func _count(kind: StringName) -> int:
		return _sites.filter(func(s: Dictionary) -> bool: return s.kind == kind).size()

	func _home_spot(i: int) -> Vector2:
		var ring := 16.0 + 7.0 * (i / 8)
		return Vector2.from_angle(TAU * (i % 8) / 8.0 + 0.2 * (i / 8)) * ring

	func _field_spot(i: int) -> Vector2:
		return Vector2.from_angle(-0.4 + i * 0.7) * 34.0

	func _add_home() -> int:
		var hub := _home_spot(_homes)
		_homes += 1
		_add(TribeDefs.Poi.HUT, hub * 0.85, -hub.normalized(), 4)
		return pois.size() - 1

	func _add_field() -> int:
		var c := _field_spot(_fields)
		_fields += 1
		var side := c.normalized().orthogonal()
		for k in 3:
			_add(TribeDefs.Poi.FIELD, c + side * (k - 1) * 3.4, side, 2)
		return pois.size() - 1

	func _add(type: int, xy: Vector2, f: Vector2, cap: int, extra := {}) -> void:
		var pos := world_of(xy)
		var up := pos.normalized()
		var f3 := _e1 * f.x + _e2 * f.y
		f3 = (f3 - up * f3.dot(up)).normalized()
		var p := {type = type, pos = pos, up = up, facing = f3, capacity = cap}
		p.merge(extra)
		pois.append(p)
