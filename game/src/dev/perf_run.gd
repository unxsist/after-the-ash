extends Node
## Dev (`--perf-run`): the same scripted session every time, for before/after numbers. It waits for the
## world, then records three phases frame by frame (Perf):
##   idle     the camera holds over the village (the world refresh, the tribe, the sky)
##   flight   low over the land and the mountains, out to orbit, around and back down (terrain LOD,
##            vegetation coming into view, first-use pipelines)
##   casts    every spell through Liora, one after another (first-use effects, sounds, brushes, storms)
##   save     with --save: one autosave (the frames that copy the world off the GPU, the write)
## Frame counts, not seconds, so the camera path is the same whatever the frame rate. It prints a summary
## and writes it as JSON to --perf-out (relative paths from the repo root; default user://perf_run.json).
##   --perf-run[=scale]   scale multiplies the phase lengths (default 1)

const SPELLS: Array[StringName] = [&"rain", &"spring", &"seed", &"uplift", &"volcano"]

var main: Node
var _phase := ""
var _phase_frames := {}  # phase -> [first index, last index] into the recorded frames
var _scale := 1.0


func _ready() -> void:
	_scale = maxf(float(Shot.arg("perf-run", "1")) if String(Shot.arg("perf-run", "")) != "" else 1.0, 0.05)
	if Shot.active():
		Shot.hold()
	_run()


func _frames(n: float) -> int:
	return maxi(int(n * _scale), 2)


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _run() -> void:
	# The world, the settlement and the tribe first.
	while main.get("caster") == null or (main.get("tribe") != null and main.get("tribe").get("crowd") == null):
		await get_tree().process_frame
	while LoadingScreen.is_covering() and not Shot.active():
		await get_tree().process_frame
	await _wait(30)
	var mon := Perf.monitor()
	mon.recording = true
	mon.recorded.clear()
	var camera: PlanetCamera = main.camera
	var caster: Caster = main.caster
	caster.cast.connect(func(id: StringName, _p: Vector3) -> void: Perf.event("cast " + String(id)))
	var start := camera.focus
	var village: Node3D = main.get("village")
	if village:
		start = (village.get("center") as Vector3).normalized()

	_begin("idle")
	camera.look_from(start, 42.0, deg_to_rad(25.0), -22.0)
	await _wait(_frames(240))

	_begin("flight")
	# Low and fast toward the nearest high ground, so the terrain and the trees stream past.
	var peak := _highest_near(start)
	var axis := start.cross(peak).normalized()
	if axis.length() < 0.5:
		axis = start.cross(Vector3.UP).normalized()
	var dir := start
	var heading := deg_to_rad(25.0)
	var n := _frames(150)
	for i in n:
		dir = dir.rotated(axis, 2.4 / main.data.radius).normalized()
		camera.look_from(dir, 30.0, heading, 0.0)
		await get_tree().process_frame
	# Out to orbit.
	n = _frames(90)
	for i in n:
		camera.look_from(dir, 30.0 * pow(1500.0 / 30.0, float(i + 1) / n), heading, 0.0)
		await get_tree().process_frame
	# Turn the globe a quarter at mid altitude.
	n = _frames(90)
	for i in n:
		dir = dir.rotated(Vector3.UP, 0.012).normalized()
		heading += 0.02
		camera.look_from(dir, lerpf(1500.0, 160.0, float(i + 1) / n), heading, 0.0)
		await get_tree().process_frame
	# And back down to the village.
	n = _frames(120)
	var from := dir
	for i in n:
		var k := float(i + 1) / n
		camera.look_from(from.slerp(start, k).normalized(), lerpf(160.0, 42.0, k), heading, -22.0 * k)
		await get_tree().process_frame
	await _wait(_frames(40))

	_begin("casts")
	for id in SPELLS:
		caster.mana = SpellDefs.MANA_MAX
		var spot: Vector3 = main.call("_demo_spot", id)
		caster.try_cast(id, spot)
		await _wait(_frames(60))
	await _wait(_frames(120))
	# With --save: one autosave, to see what it costs per frame (the capture frames and the write).
	if Shot.args.has("save"):
		_begin("save")
		if SaveGame.autosave():
			await SaveGame.saved
		await _wait(_frames(20))
	_begin("")
	mon.recording = false
	_report(mon.recorded)
	if Shot.active():
		Shot.release()
	else:
		OS.kill(OS.get_process_id())


func _begin(phase: String) -> void:
	var mon := Perf.monitor()
	var idx := mon.recorded.size()
	if _phase != "":
		_phase_frames[_phase][1] = idx - 1
	_phase = phase
	if phase != "":
		_phase_frames[phase] = [idx, idx]
		Perf.event("phase " + phase)


func _highest_near(c: Vector3) -> Vector3:
	var t := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := c.cross(t)
	var best := c
	var best_h := -INF
	for i in 200:
		var a := i * 2.399963
		var r: float = (120.0 + 280.0 * fmod(i * 0.618, 1.0)) / main.data.radius
		var d: Vector3 = (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var h: float = main.data.height_at(d)
		if h > best_h:
			best_h = h
			best = d
	return best


func _report(rec: Array) -> void:
	var out := {phases = {}, worst = [], systems = {}, scopes = {}}
	for phase in _phase_frames:
		var r: Array = _phase_frames[phase]
		out.phases[phase] = _stats(rec.slice(r[0], r[1] + 1))
	out.all = _stats(rec)
	# Per-system and per-scope cost over the whole run: mean, p99, max (ms).
	for field in ["sys", "scopes"]:
		var acc := {}
		for f in rec:
			for k in f[field]:
				if not acc.has(k):
					acc[k] = []
				acc[k].append(f[field][k] / 1000.0)
		var dst: Dictionary = out.systems if field == "sys" else out.scopes
		for k in acc:
			var v: Array = acc[k]
			v.sort()
			var total := 0.0
			for x in v:
				total += x
			dst[k] = {mean = total / rec.size(), p99 = v[int(v.size() * 0.99)], max = v[-1], frames = v.size()}
	# The worst frames by main-thread time (process + work outside it: deferred calls such as the readback).
	var sorted := rec.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _cpu(a) > _cpu(b))
	for f in sorted.slice(0, 12):
		out.worst.append({cpu = snappedf(_cpu(f), 0.01), frame = snappedf(f.frame, 0.1), process = snappedf(f.process, 0.01),
			sys = Perf._top(f.sys, 5), scopes = Perf._top(f.scopes, 6), events = ", ".join(f.events)})
	print("perf-run: ", JSON.stringify(out.phases))
	print("perf-run: all ", JSON.stringify(out.all))
	for k in _sorted_keys(out.systems):
		var s: Dictionary = out.systems[k]
		print("perf-run: system %-22s mean %6.2f  p99 %6.2f  max %7.2f ms" % [k, s.mean, s.p99, s.max])
	for k in _sorted_keys(out.scopes):
		var s: Dictionary = out.scopes[k]
		print("perf-run: scope  %-22s mean %6.2f  p99 %6.2f  max %7.2f ms  (%d frames)" % [k, s.mean, s.p99, s.max, s.frames])
	for w in out.worst:
		print("perf-run: worst %6.2f ms cpu (frame %.0f): %s | %s | %s" % [w.cpu, w.frame, w.sys, w.scopes, w.events])
	var path := String(Shot.arg("perf-out", "user://perf_run.json"))
	if not path.begins_with("user://") and not path.is_absolute_path():
		path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(out, "  "))
		print("perf-run: wrote ", path)


## Main-thread work in a frame: the processing span plus the scopes measured outside it.
static func _cpu(f: Dictionary) -> float:
	var outside := 0.0
	for k in f.scopes:
		if String(k).begins_with("~"):
			outside += f.scopes[k] / 1000.0
	return f.process + outside


static func _stats(frames: Array) -> Dictionary:
	if frames.is_empty():
		return {}
	var cpu: Array = []
	var ft: Array = []
	for f in frames:
		cpu.append(_cpu(f))
		ft.append(f.frame)
	cpu.sort()
	ft.sort()
	var total := 0.0
	for x in cpu:
		total += x
	var over := func(ms: float) -> int: return cpu.filter(func(x: float) -> bool: return x > ms).size()
	return {frames = frames.size(), cpu_mean = snappedf(total / cpu.size(), 0.01), cpu_p95 = snappedf(cpu[int(cpu.size() * 0.95)], 0.01),
		cpu_max = snappedf(cpu[-1], 0.01), over_8ms = over.call(8.0), over_16ms = over.call(16.0), over_25ms = over.call(25.0),
		frame_mean = snappedf(ft[ft.size() / 2], 0.1)}


static func _sorted_keys(d: Dictionary) -> Array:
	var keys := d.keys()
	keys.sort_custom(func(a, b) -> bool: return d[a].max > d[b].max)
	return keys
