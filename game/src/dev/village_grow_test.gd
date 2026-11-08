extends "res://src/dev/village_test.gd"
## Village growth harness (Milestone 6). Builds the starting village on the cached world (no planet
## renderer, like village_test --cpu), heals the land round it, places totems and fast-forwards growth:
## sites begun and worked stage by stage, homes and fields finished, hamlets founded.
##
##   XDG_DATA_HOME=... godot --headless res://scenes/dev/village_grow_test.tscn -- --logic
##       numbers only: the start, every site's stages, 25 new homes, timings, a save/load round trip, the
##       First Rain's places (fast, no GPU)
##   XDG_DATA_HOME=... tools/heavy.sh timeout 2400 godot --rendering-driver vulkan --fixed-fps 4 \
##       res://scenes/dev/village_grow_test.tscn -- --shot=the working notes --shot-size=1280x720
##       screenshots: <shot>_start_{game,game-far}, <shot>_stage_{0..4} (a home going up), <shot>_field_{0..3},
##       <shot>_totem_{prayer,build}, <shot>_grown10_*, <shot>_grown25_*, <shot>_hamlet
##   --hour=H (default 10), --heading=DEG, --only=start,stages,field,totems,grown (a subset of the shots)
##   --planet   the real game instead (main.tscn: terrain, scatter, sky, Main's own camera at its `village`
##              and `village-far` presets): <shot>_start_*, then the land healed and two totems placed,
##              <shot>_grown10_*, <shot>_grown25_* (+ _dusk, _high, _hamlet). Through tools/heavy.sh.

var pc: PlanetCamera
var _events: Array = []
var _fresh: Array = []  # the surface as generated (before healing)


func _ready() -> void:
	Shot.hold()
	cam = Camera3D.new()
	cam.fov = 50.0
	cam.near = 0.1
	cam.far = 12000.0
	add_child(cam)
	if Shot.args.has("planet"):
		await _planet()
		_exit()
		return
	LoadingScreen.finish()  # (the boot splash: Main finishes it; this harness has no Main)
	if not _load_world():
		_exit()
		return
	var o := data.oases[0]
	village = Village.new()
	village.name = "Village"
	add_child(village)
	village.build(data, Vector3(o.x, o.y, o.z), 60.0, null)
	_keep_site_clear(village)
	village.site_changed.connect(func(s: Dictionary) -> void: _events.append(s))
	if Shot.args.has("logic"):
		await _logic()
		_exit()
		return
	await _shots()
	_exit()


func _load_world() -> bool:
	data = PlanetData.new()
	var dir := DirAccess.open("user://world_cache/")
	var newest := ""
	var newest_t := 0
	if dir:
		for f in dir.get_files():
			var t := FileAccess.get_modified_time("user://world_cache/" + f)
			if f.ends_with(".bin") and t > newest_t:
				newest_t = t
				newest = f
	if newest == "":
		push_error("village_grow_test: no world cache; run a normal render once")
		return false
	var file := FileAccess.open_compressed("user://world_cache/" + newest, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	for v in file.get_var():
		data.oases.append(v)
	for face in 6:
		data._heights.append(file.get_var())
		data._surface.append(file.get_var())
	print("village_grow_test: world from ", newest)
	return true


# --- Numbers -----------------------------------------------------------------------------------

func _logic() -> void:
	var g := village.growth
	print("grow: START homes %d, capacity %d, fields %d (yield %.1f a day: %s), pois %s" % [g.home_count(),
		village.capacity(), village._fields.size(), village.field_yield(),
		village.fields().map(func(f: Dictionary) -> String: return "%.0f m2 q%.2f" % [f.area, f.quality]), _poi_counts()])
	_first_rain_check()
	# Before healing: how much of the land round the village could take a home?
	print("grow: before healing, a home plot: %s" % ("found" if g._plan_home(Vector3.ZERO).size() > 0 else "none"))
	_fresh = []
	for f in 6:
		_fresh.append(data._surface[f].duplicate())
	g.dev_heal(170.0)
	g.dev_totems()
	_why("hut_medium")
	print("grow: totems %s" % [village.totems().map(func(t: Dictionary) -> String: return "%s poi %d" % [t.kind, t.poi])])
	# One home, worked by three builders a game second at a time: its stages as they come.
	var id := village.begin_site(&"home")
	var s0: Dictionary = village.sites()[0]
	print("grow: site %d %s at %.0f m from the fire, stage %s, %d SITE pois, work %.0f" % [id, s0.asset,
		village.local_of(s0.pos).length(), s0.stage, (s0.pois as Array).size(), s0.work_left])
	var t := 0.0
	var last: StringName = &""
	while true:
		var list := village.sites().filter(func(s: Dictionary) -> bool: return s.id == id)
		if list.is_empty():
			break
		var s: Dictionary = list[0]
		if s.stage != last:
			print("grow:   t=%5.0f s  %-7s  progress %.2f" % [t, s.stage, s.progress])
			last = s.stage
		village.work_site(id, 3.0)
		t += 1.0
	print("grow:   t=%5.0f s  done: %d homes, capacity %d (three builders: %.1f game days of 8 min at 60%% daylight work)" % [
		t, g.home_count(), village.capacity(), t / (480.0 * 0.6)])
	# A field, the same way.
	var fid := village.begin_site(&"field")
	last = &""
	t = 0.0
	while fid >= 0:
		var list := village.sites().filter(func(s: Dictionary) -> bool: return s.id == fid)
		if list.is_empty():
			break
		var s: Dictionary = list[0]
		if s.stage != last:
			print("grow:   field t=%4.0f s  %-7s" % [t, s.stage])
			last = s.stage
		village.work_site(fid, 2.0)
		t += 1.0
	print("grow:   field done after %.0f s: yield %.1f a day" % [t, village.field_yield()])
	# Growth to +10 and +25 homes, timed.
	var times: Array[float] = []
	for target: int in [10, 25]:
		while g.home_count() < village.START_HOMES + target:
			var t0 := Time.get_ticks_usec()
			var hid := village.begin_site(&"home")
			if hid < 0:
				print("grow: no more plots at %d homes" % g.home_count())
				break
			var t1 := Time.get_ticks_usec()
			village.work_site(hid, 1e6)
			var t2 := Time.get_ticks_usec()
			times.append((t1 - t0) / 1000.0)
			times.append((t2 - t1) / 1000.0)
			if g.home_count() % 3 == 0:
				var f := village.begin_site(&"field")
				if f >= 0:
					village.work_site(f, 1e6)
			for s: Dictionary in village.sites():
				if s.kind == &"craft":
					village.work_site(s.id, 1e6)
			await get_tree().process_frame  # (the grown ground rebuilds at the end of the frame)
		var begin_ms := 0.0
		var done_ms := 0.0
		var begin_sum := 0.0
		var done_sum := 0.0
		for i in times.size():
			if i % 2 == 0:
				begin_ms = maxf(begin_ms, times[i])
				begin_sum += times[i]
			else:
				done_ms = maxf(done_ms, times[i])
				done_sum += times[i]
		print("grow: begin_site %.1f ms on average, a home's finish %.1f ms, the slowest ground cell rebuild %.1f ms (headless)" % [
			begin_sum / maxf(times.size() / 2, 1), done_sum / maxf(times.size() / 2, 1), village.cells_ms_max])
		print("grow: +%d homes: %d homes (%s), capacity %d, %d fields (yield %.1f), %d hamlets, %d buildings, %d terraces, %d pois %s; slowest begin %.0f ms, finish %.0f ms" % [
			target, g.home_count(), _clusters(), village.capacity(), village._fields.size(), village.field_yield(),
			g._hamlets.size(), village.buildings.size(), village._terraces.size(), village.pois.size(), _poi_counts(),
			begin_ms, done_ms])
	_report()
	_surfaces()
	if Shot.args.has("prop-check"):
		# (props wave 2b: the grown village's yards and clutter, checked as village_test checks the start village's)
		load("res://src/dev/village_test.gd").prop_check(village, String(Shot.arg("prop-check", "mats")).split(",", false))
	var t3 := Time.get_ticks_usec()
	var acc := 0.0
	for i in 20000:
		acc += village.ground_h(Vector2(sin(i * 0.37) * 60.0, cos(i * 0.21) * 60.0))
	print("grow: ground_h %.2f us a call over %d terraces" % [(Time.get_ticks_usec() - t3) / 20000.0, village._terraces.size()])
	# A few sites left in progress, then save, JSON round trip, rebuild and load: the same village?
	for i in 3:
		var sid := village.begin_site(&"home" if i < 2 else &"field")
		if sid >= 0:
			village.work_site(sid, 200.0 * (i + 1))
	await get_tree().process_frame
	var saved := village.save_state()
	var json := JSON.stringify(saved, "", false, true)
	print("grow: save %d ops, %d bytes as JSON" % [(saved.log as Array).size(), json.length()])
	var back: Dictionary = JSON.parse_string(json)
	# As in the game: the starting village is built on the world as generated, then the save's world
	# (here: the healed land) comes back, then the village's growth replays.
	var healed: Array = []
	for f in 6:
		healed.append(data._surface[f])
		data._surface[f] = _fresh[f]
	var o := data.oases[0]
	var v2 := Village.new()
	v2.name = "Village2"
	add_child(v2)
	v2.build(data, Vector3(o.x, o.y, o.z), 60.0, null)
	_keep_site_clear(v2)
	for f in 6:
		data._surface[f] = healed[f]
	v2.load_state(back)
	await get_tree().process_frame
	var a := _signature(village)
	var b := _signature(v2)
	print("grow: original %s" % a)
	print("grow: reloaded %s" % b)
	print("grow: SAVE ROUND TRIP %s" % ("PASS" if a == b else "FAIL"))
	if _site_dir != Vector3.ZERO:
		var nearest := INF
		for bb in village.buildings:
			if bb.get("grown", false) or String(bb.id).begins_with("hearth"):
				nearest = minf(nearest, (bb.pos as Vector3).normalized().angle_to(_site_dir) * data.radius)
		print("grow: the sacred site: nearest grown building %.0f m away (kept clear: 40 m)" % nearest)
	_first_rain_check()


func _poi_counts() -> Dictionary:
	var counts := {}
	for p in village.pois:
		if p.get("done", false):
			continue
		var k: String = TribeDefs.Poi.keys()[p.type]
		counts[k] = counts.get(k, 0) + 1
	return counts


func _clusters() -> String:
	var by := {}
	for b in village.buildings:
		if b.id in Village.KIT_HUTS or b.id == "hall":
			var c := int(b.get("cluster", 0))
			by[c] = by.get(c, 0) + 1
	var parts: Array[String] = []
	for k: int in by:
		parts.append(("village %d" % by[k]) if k == 0 else ("hamlet %d: %d" % [k, by[k]]))
	return ", ".join(parts)


## What a village is: its buildings, platforms, places, lanes and sites, as rounded sums.
func _signature(v: Village) -> Dictionary:
	var pos := Vector3.ZERO
	for b in v.buildings:
		pos += b.pos as Vector3
	var tops := 0.0
	for t in v._terraces:
		tops += float(t.top)
	var pp := Vector3.ZERO
	for p in v.pois:
		pp += (p.pos as Vector3) * float(p.capacity)
	var lanes := 0
	for pts in v._path_local:
		lanes += (pts as Array).size()
	return {buildings = v.buildings.size(), pos = "%.2f,%.2f,%.2f" % [pos.x, pos.y, pos.z], terraces = v._terraces.size(),
		tops = "%.2f" % tops, pois = v.pois.size(), poi_pos = "%.2f,%.2f,%.2f" % [pp.x, pp.y, pp.z], lanes = lanes,
		occupied = v._occupied.size(), sites = v.sites().map(func(s: Dictionary) -> String: return "%d:%s:%.2f" % [s.id, s.stage, s.progress]),
		capacity = v.capacity(), fields = v._fields.size(), batches = v._batches.keys().size()}


## The First Rain mission needs: the shrine (and SHRINE POIs), the village's own field centres
## (`_field_spots`, two) with FIELD POIs round them, PATH POIs near the plaza.
func _first_rain_check() -> void:
	var shrine := village.buildings.filter(func(b: Dictionary) -> bool: return b.id == "shrine").size()
	var spots: Array = village._field_spots
	var near := 0
	for c: Vector2 in spots:
		for p in village.pois_of(TribeDefs.Poi.FIELD):
			if village.local_of(p.pos).distance_to(c) < 6.0:
				near += 1
	var paths := village.pois_of(TribeDefs.Poi.PATH).filter(func(p: Dictionary) -> bool:
		return village.local_of(p.pos).length() < 30.0).size()
	var ok := shrine == 1 and village.pois_of(TribeDefs.Poi.SHRINE).size() >= 2 and spots.size() == 2 and near >= 8 and paths > 3
	print("grow: FIRST RAIN places %s (shrine %d, SHRINE pois %d, field centres %d with %d FIELD pois, %d PATH pois near the plaza, GRANARY %d)" % [
		"OK" if ok else "MISSING", shrine, village.pois_of(TribeDefs.Poi.SHRINE).size(), spots.size(), near, paths,
		village.pois_of(TribeDefs.Poi.GRANARY).size()])


# --- Screenshots -------------------------------------------------------------------------------

func _shots() -> void:
	var only := String(Shot.arg("only", "start,stages,field,totems,grown")).split(",")
	var base := String(Shot.arg("shot", "the working notes")).get_basename()
	var h := float(Shot.arg("hour", "10"))
	pc = PlanetCamera.new()
	pc.data = data
	add_child(pc)
	main = null
	var ground := _ground()
	_kit_sky(h, village.center, false)
	village.set_hour(h)
	village.life.snap()
	if "start" in only:
		await _game_views(base + "_start")
	var g := village.growth
	g.dev_heal(170.0)
	ground.queue_free()
	ground = _ground()
	if "stages" in only:
		# A home going up, from close by: staked, frame, walls, roof, done.
		var id := village.begin_site(&"home")
		var s: Dictionary = village.sites().filter(func(x: Dictionary) -> bool: return x.id == id)[0]
		var at: Vector3 = (s.pos as Vector3).normalized()
		var need: float = g._sites[id].need
		for k in 5:
			var f: float = [0.02, 0.2, 0.5, 0.8, 1.0][k]
			village.work_site(id, need * f - float(g._sites[id].work) if g._sites.has(id) else 0.0)
			await get_tree().process_frame
			if g._sites.has(id):
				print("village_grow_test: stage %d: %s" % [k, (g._sites[id].nodes as Array).map(func(n: Node) -> String: return String(n.name))])
			_look(at, 17.0, -28.0, 200.0 + 25.0)
			await _capture("%s_stage_%d.jpg" % [base, k])
	if "field" in only:
		var id := village.begin_site(&"field")
		print("village_grow_test: field site %d" % id)
		if id >= 0:
			var s: Dictionary = village.sites().filter(func(x: Dictionary) -> bool: return x.id == id)[0]
			var at: Vector3 = (s.pos as Vector3).normalized()
			var need: float = g._sites[id].need
			for k in 4:
				var f: float = [0.05, 0.4, 0.8, 1.0][k]
				if g._sites.has(id):
					village.work_site(id, need * f - float(g._sites[id].work))
				await get_tree().process_frame
				_look(at, 15.0, -32.0, 160.0)
				await _capture("%s_field_%d.jpg" % [base, k])
	if "totems" in only:
		g.dev_totems()
		await get_tree().process_frame
		for t: Dictionary in village.totems():
			_look((t.pos as Vector3).normalized(), 8.5, -14.0, 200.0)
			await _capture("%s_totem_%s.jpg" % [base, t.kind])
	if "grown" in only:
		for target: int in [10, 25]:
			while g.home_count() < village.START_HOMES + target:
				var hid := village.begin_site(&"home")
				if hid < 0:
					break
				village.work_site(hid, 1e6)
				if g.home_count() % 3 == 0:
					var f := village.begin_site(&"field")
					if f >= 0:
						village.work_site(f, 1e6)
				for s: Dictionary in village.sites():
					if s.kind == &"craft":
						village.work_site(s.id, 1e6)
			if target == 25:
				# a few sites going up, for life
				for i in 3:
					var sid := village.begin_site(&"home")
					if sid >= 0:
						village.work_site(sid, float(g._sites[sid].need) * [0.3, 0.55, 0.85][i])
			await get_tree().process_frame
			await get_tree().process_frame
			ground.queue_free()
			ground = _ground()
			await _game_views("%s_grown%d" % [base, target])
		for hm: Dictionary in village.hamlets():
			_look((hm.pos as Vector3).normalized(), 48.0, -26.0, 25.0)
			await _capture("%s_hamlet.jpg" % base)
			break
		print("village_grow_test: %d homes (%s), %d hamlets, capacity %d, yield %.1f" % [g.home_count(), _clusters(),
			g._hamlets.size(), village.capacity(), village.field_yield()])
	_census()


## Main's village presets through a PlanetCamera, as the player sees them.
func _game_views(base: String) -> void:
	for v in ["game", "game-far"]:
		var preset: Array = {"game": [42.0, -22.0], "game-far": [95.0, -14.0]}[v]
		pc.look_from(village.center, preset[0], deg_to_rad(float(Shot.arg("heading", "25"))), preset[1])
		pc.snap()
		pc.make_current()
		await _capture("%s_%s.jpg" % [base, v])


func _look(at: Vector3, dist: float, pitch: float, heading: float) -> void:
	pc.look_from(at, dist, deg_to_rad(heading), pitch)
	pc.snap()
	pc.make_current()


## The plain ground patch (life-coloured) round the village, rebuilt after the land changes.
func _ground() -> Node3D:
	var before := get_child_count()
	_cpu_ground(village.center, 300.0)
	var root := Node3D.new()
	root.name = "Ground"
	add_child(root)
	for i in range(get_child_count() - 2, before - 1, -1):
		var n := get_child(i)
		if n != root:
			n.reparent(root)
	return root


## Why home candidates (13-55 m from the fire, or r0..r1) are turned down (a diagnostic).
func _why(asset: String, r0 := 13.0, r1 := 55.0) -> void:
	var g := village.growth
	var why := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for k in 600:
		var a := rng.randf() * TAU
		var p := Vector2(cos(a), sin(a)) * rng.randf_range(r0, r1)
		var face := (-p).normalized()
		var pc := village._plat_center(asset, p, face)
		var pr := village._plat_radius(asset)
		var reason := "ok"
		if pc.length() < pr + 8.0:
			reason = "plaza"
		elif not village._free(pc, pr, 0.8):
			reason = "occupied"
		elif not village._dry(pc, pr):
			reason = "wet"
		else:
			var span := village._ground_span(pc, pr)
			if span.y <= 0.7:
				reason = "low"
			elif span.x > Village._max_span(pr):
				reason = "steep %.0f" % span.x
			elif village._near_lane(p, float(village.kit.info(asset).get("footprint", 3.0)) + 0.5):
				reason = "lane"
			elif g._life(pc, pr) < g.HEAL_MIN:
				reason = "dead"
		if reason == "wet" and village.height(pc) >= 0.9:
			reason = "wet (sim water)"
		why[reason] = why.get(reason, 0) + 1
	print("grow: why (%s, %.0f-%.0f m, 600 candidates): %s" % [asset, r0, r1, why])


# --- The real game -----------------------------------------------------------------------------

func _planet() -> void:
	for kv in [["view", "village"], ["clouds", "0"], ["people", "25"]]:
		if not Shot.args.has(kv[0]):
			Shot.args[kv[0]] = kv[1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	while not (main.get("village") is Village and (main.village as Village).is_built):
		await get_tree().process_frame
	for i in 8:
		await get_tree().process_frame
	village = main.village
	data = main.data
	main.sky.paused = true
	_hide_ui.call_deferred()
	var base := String(Shot.arg("shot", "the working notes")).get_basename()
	var h := float(Shot.arg("hour", "10"))
	var g := village.growth
	print("village_grow_test: start: %d homes, capacity %d, yield %.1f" % [g.home_count(), village.capacity(),
		village.field_yield()])
	if not Shot.args.has("focus-ids"):  # (premium buildings: --focus-ids skips the wide views)
		await _main_views(base + "_start", h)
	# The player has healed the land round the village (rain, springs, seeds) and set two totems.
	g.dev_heal(float(Shot.arg("heal", "230")))
	# Let the live ecology settle (a few readbacks of the sim): life stays where the land can hold it
	# and fades off bare rock, and the village then grows on what the sim says is healed, as in play.
	for i in int(Shot.arg("settle-frames", "48")):
		await get_tree().process_frame
	_rescatter(230.0)
	g.dev_totems()
	for target: int in [10, 25]:
		while g.home_count() < village.START_HOMES + target:
			var hid := village.begin_site(&"home")
			if hid < 0:
				print("village_grow_test: no plot at %d homes" % g.home_count())
				_why("hut_small")
				_why("hut_small", 66.0, 190.0)
				break
			village.work_site(hid, 1e6)
			if g.home_count() % 3 == 0:
				var f := village.begin_site(&"field")
				if f >= 0:
					village.work_site(f, 1e6)
			for s: Dictionary in village.sites():
				if s.kind == &"craft":
					village.work_site(s.id, 1e6)
		if target == 25:
			for i in 3:
				var sid := village.begin_site(&"home")
				if sid >= 0:
					village.work_site(sid, float(g._sites[sid].need) * [0.3, 0.55, 0.85][i])
		# the new planting and the wild wood's withering run on the world clock: let them settle
		var sc: Scatter = main.get_node_or_null("Scatter")
		if sc:
			sc.time += 300.0
		for i in 6:
			await get_tree().process_frame
		print("village_grow_test: +%d: %d homes, capacity %d, %d fields (yield %.1f), %d hamlets" % [target,
			g.home_count(), village.capacity(), village._fields.size(), village.field_yield(), g._hamlets.size()])
		if not Shot.args.has("focus-ids"):
			await _main_views("%s_grown%d" % [base, target], h)
	if Shot.args.has("focus-ids"):
		await _focus_views(base, h)
		_census()
		return
	_main_view("village-far", 18.3)
	await _capture("%s_grown25_dusk_village-far.jpg" % base)
	_main_view("village-high", h)
	await _capture("%s_grown25_high.jpg" % base)
	for hm: Dictionary in village.hamlets():
		main.camera.look_from((hm.pos as Vector3).normalized(), 55.0, deg_to_rad(25.0), -24.0)
		main.camera.snap()
		await _capture("%s_grown25_hamlet.jpg" % base)
		break
	_census()


## Premium buildings: `--focus-ids=hall,hut_large,...` frames the first placed piece of each id with Main's own camera
## (game light, terrain, scatter), `--focus-alt` (default 26 m) up at `--focus-tilt`, by day (`--hour`) and at dusk
## (17.6): <shot>_focus_<id>_{day,dusk}.jpg. Ids not placed are printed and skipped.
func _focus_views(base: String, h: float) -> void:
	var alt := float(Shot.arg("focus-alt", "26"))
	var tilt := float(Shot.arg("focus-tilt", "-22"))
	for id in String(Shot.arg("focus-ids", "")).split(",", false):
		var m := village.kit.mesh(id)
		var at := Vector3.ZERO
		for n in village.find_children("*", "GeometryInstance3D", true, false):
			if n is MeshInstance3D and (n as MeshInstance3D).mesh == m:
				at = (n as Node3D).global_position
				break
			if n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh and (n as MultiMeshInstance3D).multimesh.mesh == m \
					and (n as MultiMeshInstance3D).multimesh.instance_count > 0:  # (batched yard pieces)
				var mm := (n as MultiMeshInstance3D).multimesh
				at = (n as Node3D).global_transform * mm.get_instance_transform(0).origin
				break
		if at == Vector3.ZERO:
			print("village_grow_test: focus: %s not placed" % id)
			continue
		var d := at.normalized()
		for hh: float in [h, 17.6]:
			main.sky.set_local_hour(d, hh)
			village.set_hour(hh)
			village.life.snap()
			main.camera.look_from(d, alt, deg_to_rad(float(Shot.arg("heading", "25"))), tilt)
			main.camera.snap()
			main.camera.make_current()
			await _capture("%s_focus_%s_%s.jpg" % [base, id, "day" if hh == h else "dusk"])


func _main_views(base: String, h: float) -> void:
	for v in ["village", "village-far"]:
		_main_view(v, h)
		await _capture("%s_%s.jpg" % [base, v])


func _main_view(v: String, h: float) -> void:
	var c := village.center
	main.sky.set_local_hour(c, h)
	village.set_hour(h)
	village.life.snap()
	var views: Dictionary = (main.get_script() as GDScript).get_script_constant_map().get("VIEWS", {})
	var preset: Array = views.get(v, [180.0, -38.0])
	main.camera.look_from(c, preset[0], deg_to_rad(float(Shot.arg("heading", "25"))), preset[1])
	main.camera.snap()
	main.camera.make_current()


## Scatter re-reads the healed ground round the village now (the live sim would within seconds).
func _rescatter(r: float) -> void:
	var sc: Scatter = main.get_node_or_null("Scatter")
	if sc == null:
		return
	var regions := {}
	for j in range(-12, 13):
		for i in range(-12, 13):
			var p := Vector2(i, j) * r / 12.0
			if p.length() <= r:
				regions[PlanetData.region_of(village.dir_at(p))] = true
	sc.refresh_regions(regions.keys(), true)
	sc.update(INF)


## Draw surfaces by kind of node (a diagnostic): what each new home costs.
func _surfaces() -> void:
	var by := {}
	for n in village.find_children("*", "GeometryInstance3D", true, false):
		var mesh: Mesh = null
		if n is MeshInstance3D:
			mesh = (n as MeshInstance3D).mesh
		elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh:
			mesh = (n as MultiMeshInstance3D).multimesh.mesh
		if mesh == null:
			continue
		var key := String(n.name)
		for c in "0123456789@":
			key = key.replace(c, "")
		key = key.trim_suffix("_").trim_suffix("_h")
		by[key] = by.get(key, 0) + mesh.get_surface_count()
	var keys := by.keys()
	keys.sort_custom(func(a, b) -> bool: return by[a] > by[b])
	print("grow: surfaces by kind: %s" % ", ".join(keys.slice(0, 24).map(func(k) -> String: return "%s %d" % [k, by[k]])))


var _site_dir := Vector3.ZERO


## As Main does: the sacred site's hill stays clear of the village.
func _keep_site_clear(v: Village) -> void:
	var ss: Script = load("res://src/sites/sacred_site.gd") if ResourceLoader.exists("res://src/sites/sacred_site.gd") else null
	if ss and ss.has_method("pick_spot"):
		_site_dir = ss.pick_spot(data)
		v.keep_clear(_site_dir, 40.0)
