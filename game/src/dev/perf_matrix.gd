extends Node
## Dev (`--perf-matrix=SPEC`, playtest on a real GPU): measured render cost, from one load of main.tscn.
##   SPEC   comma-separated cells: `view@hour[+toggle...]`, for example
##          `village@10,village@17.6,high@10,village@10+noclouds+nossil`
## Each cell warms for --warm frames (default 60: temporal history, cascades, grass rings), then measures
## --measure frames (default 120):
##   gpu   the Shot viewport's GPU time (RenderingServer.viewport_get_measured_render_time_gpu), mean and p95
##   wall  the time between frames (includes the simulation's compute and the CPU; there is no vsync or
##         presentation in a background session, so this is the real frame budget)
##   cpu   main-thread process time
##   steps the renderer's timestamps, averaged by name (needs `--gpu-profile` before `--`, which turns the
##         engine's capture on)
## Run it through `--view=village --shot=x --timescale=0 --no-mission`; --quality=N sets the preset at
## startup (foliage density is decided at setup, so each preset needs its own run). --matrix-out=FILE writes
## JSON (relative paths: the repo root); --matrix-shots=DIR saves a JPG of each cell.
##
## Toggles: noclouds noatmo noshafts nocontact noao nossil nofog noshadow nofoliage nograss novillage notribe
##          noocean nowater nosim noglow taa noaa nopools nolights nohalos q0 q1 q2 q3 (the last four: cloud detail
##          only) crowdfar (every villager drawn with the far version) crowdnoshadow (the crowd casts no shadows).

const VIEWS := {
	"orbit": [1900.0, 0.0],
	"high": [520.0, 0.0],
	"mid": [170.0, 0.0],
	"low": [55.0, 6.0],
	"ground": [14.0, 10.0],
	"close": [5.0, 12.0],
	"eye": [2.6, 14.0],
	"ash-eye": [2.6, 10.0],
	"ash-close": [7.0, -25.0],
	"shore": [9.0, -12.0],
	"cliff": [24.0, 4.0],
	"village": [42.0, -22.0],
	"plaza": [16.0, -42.0],
	"site": [30.0, -14.0],
	"village-far": [95.0, -14.0],
}

var main: Node
var _toggles: PackedStringArray = []
var _vp: SubViewport


func _ready() -> void:
	process_priority = 100000  # after TimeOfDay and friends, which rewrite some of what the toggles set
	Shot.hold()
	get_tree().create_timer(float(Shot.arg("matrix-timeout", "1800")), true, false, true).timeout.connect(func() -> void:
		push_error("perf-matrix: timed out")
		OS.kill(OS.get_process_id()))
	_run()


func _process(_d: float) -> void:
	var sky: TimeOfDay = main.get("sky")
	var atmo: AtmosphereEffect = main.get("atmosphere")
	if sky == null or atmo == null or sky.sun == null:
		return
	if "noshadow" in _toggles:
		sky.sun.shadow_enabled = false
		sky.moon.shadow_enabled = false
		atmo.sun_light = Vector3.ZERO
	if "nocontact" in _toggles:
		atmo.contact_steps = 0
	if "noao" in _toggles:
		atmo.ao_strength = 0.0
	if "nossil" in _toggles:
		(main.get("environment") as Environment).ssil_enabled = false
	# (M8 world: the village's decals and lights, per pixel. VillageLife shows them again every frame.)
	var village: Node3D = main.get("village")
	var life: Variant = village.get("life") if village else null
	if life:
		if "nopools" in _toggles:
			for rec: Dictionary in life.get("_pools"):
				(rec.decal as Node3D).visible = false
		if "nolights" in _toggles:
			for rec: Dictionary in life.get("_lights"):
				(rec.light as Node3D).visible = false
			(life.get("_fire_light") as Node3D).visible = false


func _run() -> void:
	while main.get("caster") == null or main.get("camera") == null:
		await get_tree().process_frame
	var tribe: Node = main.get("tribe")
	while tribe != null and tribe.get("crowd") == null:
		await get_tree().process_frame
	await _frames(8)
	_vp = Shot.ui_parent() as SubViewport
	RenderingServer.viewport_set_measure_render_time(_vp.get_viewport_rid(), true)
	var atmo: AtmosphereEffect = main.get("atmosphere")
	atmo.measure = true
	var rows: Array = []
	var warm := int(Shot.arg("warm", "60"))
	var measure := int(Shot.arg("measure", "120"))
	var shots := String(Shot.arg("matrix-shots", ""))
	if shots != "":
		shots = _abs(shots)
		DirAccess.make_dir_recursive_absolute(shots)
	print("perf-matrix: adapter %s, driver %s, quality %d, size %s" % [RenderingServer.get_video_adapter_name(),
		RenderingServer.get_current_rendering_driver_name(), GameSettings.quality, _vp.size])
	var specs := String(Shot.arg("perf-matrix", "village@10")).split(",", false)
	var first := true
	for spec in specs:
		var parts := spec.split("+")
		var vh := parts[0].split("@")
		var view := vh[0]
		var hour := float(vh[1]) if vh.size() > 1 else 10.0
		_toggles = parts.slice(1)
		_apply_toggles()
		_place(view, hour)
		await _frames(warm * (3 if first else 1))  # the first cell also waits out first-use pipelines
		first = false
		var row: Dictionary = await _measure(spec, measure)
		rows.append(row)
		_print_row(row)
		if shots != "":
			await RenderingServer.frame_post_draw
			var img := _vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			var file_name := spec.replace("@", "_").replace("+", "_")
			img.save_jpg(shots.path_join("q%d_%s.jpg" % [GameSettings.quality, file_name]), 0.9)
	var out := String(Shot.arg("matrix-out", ""))
	if out != "":
		var path := _abs(out)
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify({adapter = RenderingServer.get_video_adapter_name(),
				driver = RenderingServer.get_current_rendering_driver_name(), quality = GameSettings.quality,
				size = str(_vp.size), rows = rows}, "  "))
			f.close()
	print("perf-matrix: done")
	OS.kill(OS.get_process_id())


func _abs(p: String) -> String:
	if p.is_absolute_path():
		return p
	return ProjectSettings.globalize_path("res://").path_join("..").path_join(p).simplify_path()


func _place(view: String, hour: float) -> void:
	var camera: PlanetCamera = main.get("camera")
	var sky: TimeOfDay = main.get("sky")
	var preset: Array = VIEWS.get(view, [42.0, -22.0])
	var focus: Vector3 = main.get("oasis_dir")
	var village: Node3D = main.get("village")
	if view in ["village", "village-far", "plaza"] and village:
		focus = (village.get("center") as Vector3).normalized()
	elif view == "site" and main.get("site"):
		focus = main.get("site_dir")
	elif view == "cliff":
		focus = _steepest(focus)
	elif view == "close":
		pass
	elif view == "eye":
		focus = (main.get("heroine") as Node3D).global_position.normalized()
	elif view in ["ash-eye", "ash-close"]:
		focus = _ashiest(focus)
	elif view == "shore":
		focus = _shore(focus)
	else:
		focus = (focus + focus.cross(Vector3.UP).normalized() * 0.05).normalized()
	camera.look_from(focus, preset[0], deg_to_rad(float(Shot.arg("heading", "25"))), preset[1])
	camera.snap()
	sky.set_local_hour(focus, hour)


## Open ash on gentle ground, away from the village.
func _ashiest(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := -INF
	for i in 400:
		var a := i * 2.399963
		var r: float = (70.0 + 130.0 * sqrt(float(i) / 400.0)) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		var su := data.surface_at(d)
		var flat := absf(data.height_at((d + t * 2.0 / data.radius).normalized()) - h)
		var s := su.r * 2.0 + su.a * 2.0 - su.g * 3.0 - flat
		if s > best_s and h > 3.0:
			best_s = s
			best = d
	return best


## A beach near the village.
func _shore(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := INF
	for i in 400:
		var a := i * 2.399963
		var r: float = (40.0 + 90.0 * sqrt(float(i) / 400.0)) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var s := absf(data.height_at(d) - 0.6) + r
		if s < best_s:
			best_s = s
			best = d
	return best


## The steepest ground within about 150 m.
func _steepest(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := -1.0
	for i in 500:
		var a := i * 2.399963
		var r: float = 150.0 * sqrt(float(i) / 500.0) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var dd := (d + t * 3.0 / data.radius).normalized()
		var ee := (d + b * 3.0 / data.radius).normalized()
		var s := absf(data.height_at(dd) - data.height_at(d)) + absf(data.height_at(ee) - data.height_at(d))
		if s > best_s and data.height_at(d) > 2.0:
			best_s = s
			best = d
	return best


## Everything back on, then this cell's toggles off.
func _apply_toggles() -> void:
	var t := _toggles
	var atmo: AtmosphereEffect = main.get("atmosphere")
	var env: Environment = main.get("environment")
	var sky: TimeOfDay = main.get("sky")
	var scatter: Node3D = main.get("_scatter")
	var terrain: Terrain = main.get("terrain")
	var ocean: Node3D = main.get("ocean")
	var world: Node = main.get("world")
	GameSettings.cloud_quality = GameSettings.quality
	for i in 4:
		if ("q%d" % i) in t:
			GameSettings.cloud_quality = i
	GameSettings.apply()
	atmo.clouds_enabled = not "noclouds" in t
	atmo.enabled = not "noatmo" in t
	atmo.shafts_enabled = not "noshafts" in t
	env.ssao_enabled = GameSettings.preset().ssao >= 0 and not "noao" in t
	env.ssil_enabled = GameSettings.preset().ssil >= 0 and not "nossil" in t
	env.glow_enabled = not "noglow" in t
	if "nofog" in t:
		env.volumetric_fog_enabled = false
		sky.mist.visible = false
	elif sky._mist_on:
		env.volumetric_fog_enabled = true
		sky.mist.visible = true
	if scatter:
		scatter.visible = not "nofoliage" in t
		var grass := scatter.get_node_or_null("GrassField") as Node3D
		if grass:
			grass.visible = not "nograss" in t
	var village: Node3D = main.get("village")
	if village:
		village.visible = not "novillage" in t
	if village and village.get("life") and village.get("life").get("_halos"):
		(village.get("life").get("_halos") as Node3D).visible = not "nohalos" in t
	var tribe: Node3D = main.get("tribe")
	if tribe:
		tribe.visible = not "notribe" in t
		var crowd: Crowd = tribe.get("crowd")
		if crowd:
			crowd.far_override = 0.0 if "crowdfar" in t else -1.0
			crowd.shadows = not "crowdnoshadow" in t
	var site: Node3D = main.get("site")
	if site:
		site.visible = not "nosite" in t
		# (site-KEY hides one of the site's particle emitters; printed once, to see which are running)
		var emit: Dictionary = site.get("_emit")
		for key in emit:
			var p: GPUParticles3D = emit[key]
			p.visible = not ("site-" + String(key)) in t
			if p.emitting and t.is_empty():
				print("perf-matrix: site emitter ", key, " is emitting, ratio ", p.amount_ratio)
	if ocean:
		ocean.visible = not "noocean" in t
	for c in terrain._chunks:
		if c.water:
			(c.water as MeshInstance3D).layers = 0 if "nowater" in t else 1
	if world:
		world.process_mode = Node.PROCESS_MODE_DISABLED if "nosim" in t else Node.PROCESS_MODE_INHERIT
	if "taa" in t:
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		_vp.use_taa = true
	elif "noaa" in t:
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		_vp.use_taa = false


func _measure(spec: String, n: int) -> Dictionary:
	var rd := RenderingServer.get_rendering_device()
	var gpu: Array = []
	var wall: Array = []
	var cpu: Array = []
	var steps := {}
	var total_frames := 0
	var t_prev := Time.get_ticks_usec()
	var sys := {}
	var scopes := {}
	for i in n:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		wall.append((now - t_prev) / 1000.0)
		t_prev = now
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(_vp.get_viewport_rid()))
		var recs := Perf.recent(1)
		if not recs.is_empty():
			cpu.append(recs[0].process)
			for k in recs[0].sys:
				sys[k] = sys.get(k, 0.0) + recs[0].sys[k] / 1000.0
			for k in recs[0].scopes:
				scopes[k] = scopes.get(k, 0.0) + recs[0].scopes[k] / 1000.0
		var count := rd.get_captured_timestamps_count()
		if count > 1:
			total_frames += 1
			for j in count - 1:
				var nm := rd.get_captured_timestamp_name(j)
				var dt := (rd.get_captured_timestamp_gpu_time(j + 1) - rd.get_captured_timestamp_gpu_time(j)) / 1000000.0
				if nm.begins_with("vp_"):
					nm = "(vp marker)"
				steps[nm] = steps.get(nm, 0.0) + dt
	var step_list: Array = []
	for k in steps:
		step_list.append([k, snappedf(steps[k] / maxf(total_frames, 1), 0.001)])
	step_list.sort_custom(func(a: Array, b: Array) -> bool: return a[1] > b[1])
	var sys_list: Array = []
	for k in sys:
		sys_list.append([k, snappedf(sys[k] / n, 0.01)])
	sys_list.sort_custom(func(a: Array, b: Array) -> bool: return a[1] > b[1])
	var scope_list: Array = []
	for k in scopes:
		scope_list.append([k, snappedf(scopes[k] / n, 0.01)])
	scope_list.sort_custom(func(a: Array, b: Array) -> bool: return a[1] > b[1])
	return {spec = spec, gpu_mean = _mean(gpu), gpu_p95 = _p(gpu, 0.95), wall_mean = _mean(wall), wall_p50 = _p(wall, 0.5),
		wall_p95 = _p(wall, 0.95), wall_max = _p(wall, 1.0), cpu_mean = _mean(cpu), cpu_p95 = _p(cpu, 0.95),
		steps = step_list, systems = sys_list.slice(0, 10), scopes = scope_list.slice(0, 10)}


func _print_row(r: Dictionary) -> void:
	print("perf-matrix: %-34s gpu %6.2f (p95 %6.2f) | wall %6.2f (p95 %6.2f, max %6.1f) = %5.0f fps | cpu %5.2f (p95 %5.2f)" % [
		r.spec, r.gpu_mean, r.gpu_p95, r.wall_p50, r.wall_p95, r.wall_max, 1000.0 / maxf(r.wall_p50, 0.01), r.cpu_mean, r.cpu_p95])
	var parts: PackedStringArray = []
	for s in r.steps.slice(0, 16):
		if s[1] >= 0.05:
			parts.append("%s %.2f" % [s[0], s[1]])
	print("perf-matrix:   steps: ", ", ".join(parts))
	parts = []
	for s in r.systems.slice(0, 6):
		if s[1] >= 0.1:
			parts.append("%s %.2f" % [s[0], s[1]])
	print("perf-matrix:   cpu: ", ", ".join(parts))


static func _mean(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var s := 0.0
	for x in a:
		s += x
	return snappedf(s / a.size(), 0.01)


static func _p(a: Array, q: float) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	return snappedf(b[mini(int(b.size() * q), b.size() - 1)], 0.01)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
