extends Node
## Dev (`--view=village --save-test`): proves a save round trip in one run.
##   1. A fresh world: casts rain, a volcano and seeds near the oasis and fast-forwards the simulation, moves
##      the camera and the clock, gives Liora a new spot and registers a probe system with mixed data.
##   2. Holds the simulation still and autosaves (the async path the game uses), then checks the files
##      against the live state: MD5 of every face of every cubemap on the GPU vs world.bin.
##   3. Reloads the scene, which starts from the save (the simulation held still), and checks the restored
##      world against the files: the GPU cubemaps, PlanetData's CPU copy, the camera, the hour, Liora, mana
##      and the probe system's load_state().
## Prints "save-test: PASS" or "save-test: FAIL ..." and quits. `--save-test=write` stops after step 2
## (for a screenshot of the saved world with --shot; then `--view=village --continue --shot=...` shows the
## restored one).

var _phase := 1
var _expect := {}
var _restored := {}
var _fails: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if Shot.active():
		Shot.hold()
	_phase_one()


func _main() -> Node:
	return get_tree().current_scene


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _ready_world() -> void:
	while true:
		var m := _main()
		if m and m.get("caster") != null and (m.get("tribe") == null or m.get("tribe").get("crowd") != null) \
				and (Shot.active() or not LoadingScreen.is_covering()):
			break
		await get_tree().process_frame
	await _frames(5)


func _phase_one() -> void:
	await _ready_world()
	var m := _main()
	var world: WorldSim = m.world
	var caster: Caster = m.caster
	print("save-test: world ready, casting")
	for id: StringName in [&"rain", &"volcano", &"seed", &"spring"]:
		caster.try_cast(id, m.call("_demo_spot", id), true)
	world.fixed_steps_per_frame = 12
	await _frames(30)
	world.fixed_steps_per_frame = 0
	# Something to restore beyond the world: the view, the clock, Liora, mana, a system.
	var cam: PlanetCamera = m.camera
	cam.look_from((m.oasis_dir as Vector3).rotated(Vector3.UP, 0.05), 63.0, 1.1, -12.0)
	(m.sky as TimeOfDay).time = 0.37
	(m.sky as TimeOfDay).season = 0.61
	caster.mana = 41.5
	var hero: Node3D = m.get("heroine")
	if hero:
		hero.call("place", (m.oasis_dir as Vector3).rotated(Vector3.RIGHT, 0.02), Vector3.UP)
	var probe := _Probe.new()
	probe.name = "SaveProbe"
	m.add_child(probe)
	probe.value = {n = 7, v = Vector3(1, 2, 3), list = [1, "two", 3.5], bytes = PackedByteArray([1, 2, 3, 250])}
	SaveGame.register("probe", probe)
	world.paused = true
	await _frames(3)
	print("save-test: autosaving")
	var t0 := Time.get_ticks_msec()
	SaveGame.autosave()
	await SaveGame.saved
	print("save-test: autosave took %d ms (wall, includes the frames it spreads over)" % (Time.get_ticks_msec() - t0))
	var live := _gpu_hashes(m)
	var files := _file_hashes()
	_expect = {textures = files, engine = _file_engine(), probe = probe.value.duplicate(true)}
	for k in live:
		if live[k] != files.get(k):
			_fail("saved %s differs from the live state" % k)
	print("save-test: %d cubemaps saved, %s on disk" % [files.size(), _sizes()])
	if String(Shot.arg("save-test", "")) == "write":
		print("save-test: written")
		if Shot.active():
			Shot.release()
		else:
			OS.kill(OS.get_process_id())
		return
	# Second half: start again from the save, with the simulation held still.
	_phase = 2
	SaveGame.force_load = true
	SaveGame.hold_world = true
	SaveGame.skip_quit_save = true
	print("save-test: reloading from the save")
	# The restored values, the moment load_into() has put them back (before mana and the clock move on).
	SaveGame.loaded.connect(func(_slot: String) -> void: _restored = _engine_of(_main()), CONNECT_ONE_SHOT)
	get_tree().reload_current_scene()
	await get_tree().process_frame
	_phase_two()


func _phase_two() -> void:
	var t0 := Time.get_ticks_msec()
	await _ready_world()
	var m := _main()
	print("save-test: restored world ready after %d ms" % (Time.get_ticks_msec() - t0))
	if not SaveGame.continuing:
		_fail("the save was not loaded")
	var probe := _Probe.new()
	probe.name = "SaveProbe"
	m.add_child(probe)
	SaveGame.register("probe", probe)  # registers after load_into: gets its state deferred
	await _frames(2)
	var gpu := _gpu_hashes(m)
	var want: Dictionary = _expect.textures
	for k in want:
		if gpu.get(k) != want[k]:
			_fail("restored %s differs from the save" % k)
	# PlanetData's CPU copy.
	var data: PlanetData = m.data
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	for f in 6:
		ctx.update(data._heights[f].to_byte_array())
	var cpu_h := ctx.finish().hex_encode()
	if cpu_h != want.height:
		_fail("PlanetData's CPU heights differ from the save")
	var got := _restored
	var exp: Dictionary = _expect.engine
	if got.is_empty():
		_fail("SaveGame.loaded never fired")
	for k in exp:
		var a: Variant = exp[k]
		var b: Variant = got.get(k)
		var same: bool = (a is Vector3 and (a as Vector3).distance_to(b) < 1e-4) or (a is float and absf(a - b) < 1e-4) or a == b
		if not same:
			_fail("%s: saved %s, restored %s" % [k, a, b])
	if str(probe.value) != str(_expect.probe):
		_fail("probe system: saved %s, restored %s" % [_expect.probe, probe.value])
	if _fails.is_empty():
		print("save-test: PASS (%d cubemaps x 6 faces identical on the GPU, CPU heights, view, clock, Liora, mana, probe system)" % want.size())
	else:
		print("save-test: FAIL ", "; ".join(_fails))
	OS.kill(OS.get_process_id())


func _fail(msg: String) -> void:
	_fails.append(msg)
	print("save-test: mismatch: ", msg)


func _engine_of(m: Node) -> Dictionary:
	var cam: PlanetCamera = m.camera
	var out := {cam_focus = cam._focus_goal, cam_alt = cam._altitude_goal, cam_heading = cam._heading_goal,
		cam_tilt = cam._tilt_goal, time = (m.sky as TimeOfDay).time, season = (m.sky as TimeOfDay).season,
		mana = float(m.caster.mana), clock = (m.world as WorldSim).sim_clock,
		effects = (m.world as WorldSim).save_state().effects.size()}
	var hero: Node3D = m.get("heroine")
	if hero:
		out.hero = hero.get("dir")
	if m.get("site"):
		out.site = m.get("site_dir")  # the sacred site stays on its hill across Continue
	return out


## The engine values as written in state.bin, in _engine_of()'s terms.
func _file_engine() -> Dictionary:
	var f := FileAccess.open_compressed(SaveGame._dir("slot0") + "state.bin", FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		_fail("state.bin can't be opened")
		return {}
	var st: Dictionary = f.get_var()
	var e: Dictionary = st.engine
	# Mana lives in the caster's own state since it registered as a system (M6); the engine keeps it otherwise.
	var mana: float = e.get("mana", (st.get("systems", {}) as Dictionary).get("caster", {}).get("mana", 0.0))
	var out := {cam_focus = e.camera.focus, cam_alt = e.camera.altitude, cam_heading = e.camera.heading,
		cam_tilt = e.camera.tilt, time = e.time, season = e.season, mana = mana, clock = e.world.clock,
		effects = (e.world.effects as Array).size()}
	if e.has("hero"):
		out.hero = e.hero.dir
	if e.has("site_dir"):
		out.site = e.site_dir
	print("save-test: state.bin engine: ", out)
	return out


## MD5 of the six faces of every cubemap, read back synchronously.
func _gpu_hashes(m: Node) -> Dictionary:
	var rids := {height = (m.data as PlanetData).height_rid(), surface = (m.data as PlanetData).surface_rid()}
	rids.merge((m.world as WorldSim).state_textures())
	var rd := RenderingServer.get_rendering_device()
	var out := {}
	for k in rids:
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_MD5)
		for f in 6:
			ctx.update(rd.texture_get_data(rids[k], f))
		out[k] = ctx.finish().hex_encode()
	return out


func _file_hashes() -> Dictionary:
	var f := FileAccess.open_compressed(SaveGame._dir("slot0") + "world.bin", FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	var out := {}
	if f == null:
		_fail("world.bin can't be opened")
		return out
	var header: Dictionary = f.get_var()
	for i in (header.names as Array).size():
		var key: String = f.get_var()
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_MD5)
		for face in 6:
			ctx.update(f.get_var())
		out[key] = ctx.finish().hex_encode()
	return out


func _sizes() -> String:
	var parts: PackedStringArray = []
	for n in ["meta.cfg", "state.bin", "world.bin"]:
		var f := FileAccess.open(SaveGame._dir("slot0") + "" + n, FileAccess.READ)
		parts.append("%s %.1f MB" % [n, f.get_length() / 1048576.0 if f else -1.0])
	return ", ".join(parts)


class _Probe extends Node:
	var value := {}

	func save_state() -> Dictionary:
		return value.duplicate(true)

	func load_state(d: Dictionary) -> void:
		value = d.duplicate(true)
