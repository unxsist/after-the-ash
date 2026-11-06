extends Node
## SaveGame (autoload): saving and continuing a world (Milestone 6, the plan of milestone 6 "Saving").
##
## Systems with state register themselves and implement:
##     func save_state() -> Dictionary      # plain data (numbers, strings, arrays, dictionaries, vectors, PackedArrays)
##     func load_state(d: Dictionary) -> void
## A save (user://saves/<slot>/) holds:
##   meta.cfg    small and plain: when, how long played, the seed, the hour, people and life (for menus)
##   state.bin   ZSTD: {engine, systems}. engine = the seed, time of day and season, the camera, Liora's place,
##               the sacred site, mana (when the caster doesn't save itself), and WorldSim's clock, water
##               step and running effects (with their ids). systems = every registered save_state().
##   world.bin   ZSTD: the GPU world, every face of every state cubemap: height and surface (PlanetData),
##               water, flux, velocity, flow, sediment a/b, lava, lava_flux, eco, surface2 (WorldSim).
## A save is written to <slot>.new/ and swapped in when complete, so a crash never leaves half a save.
##
## When:
##   - every AUTOSAVE_SECONDS of play: the simulation pauses for the few frames it takes to copy the cubemaps
##     off the GPU (one cubemap per frame), then a worker thread compresses and writes; a small ember and
##     "Saving" show in the corner meanwhile,
##   - when Main leaves the tree (quit, quit to the title) or the window is closed: at once, synchronously.
##   Nothing is saved on the title (no play yet) or in dev runs (--shot, --view, --perf-run...; pass --save).
##
## Continuing: Main asks wants_load() at startup. Then begin_load() reads the state and starts reading the
## world on a worker thread (the seed comes back first: the world is generated or loaded from cache with it),
## restore_world() puts the saved cubemaps in place before the simulation, Scatter and the settlement are
## built, and load_into() hands every registered system its state once the settlement exists (systems that
## register later, like the mission, get theirs when they register). apply_view() restores the hour and the
## camera (at once without the title, or when Continue starts the descent).
## The title's New Journey calls start_new_journey(): the scene reloads fresh and the next save overwrites.

signal saved(slot: String)
signal loaded(slot: String)

const AUTOSAVE_SECONDS := 240.0
const VERSION := 1
const ROOT := "user://saves/"

## The player chose a new journey: the next start ignores the save (until it is overwritten).
var new_journey := false
## A save was restored in this session (Main's descent then returns to the saved view).
var continuing := false
## Load at the next start even in a dev run (the save test's second half).
var force_load := false
## Tests: the restored simulation starts paused; the next quit doesn't save.
var hold_world := false
var skip_quit_save := false
## Seconds of play in this journey (carried over from the save).
var play_seconds := 0.0

var _systems := {}  # key -> Node
var _main: Node
var _pending := {}  # key -> saved state not yet given to its system
var _engine := {}  # the engine part of the save being restored
var _restored := false  # load_into() ran: late registrants get their state at once
var _read_task := -1
var _read := {}  # filled by the world.bin reader (worker thread)
var _autosave_left := AUTOSAVE_SECONDS
var _job := {}  # the autosave in progress
var _glyph: Control
var _quit_saved_msec := -100000


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if Shot.args.has("save-test"):
		var t: Node = load("res://src/save/save_test.gd").new()
		t.name = "SaveTest"
		add_child(t)


## A system with state joins the save (key is stable across versions: "tribe", "village", "caster", ...).
func register(key: String, node: Node) -> void:
	_systems[key] = node
	if _restored and _pending.has(key):
		_give.call_deferred(key)


func unregister(key: String) -> void:
	_systems.erase(key)


## Forgets systems that were freed (the last scene's, after a reload) and haven't registered again.
func _prune() -> void:
	for key in _systems.keys():
		if not is_instance_valid(_systems[key]):
			_systems.erase(key)


func has_save(slot := "slot0") -> bool:
	return FileAccess.file_exists(_dir(slot) + "state.bin") and FileAccess.file_exists(_dir(slot) + "world.bin")


## What the menus can show about a save: {saved_at (unix), play_seconds, hour, people, life} or {}.
func save_info(slot := "slot0") -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(_dir(slot) + "meta.cfg") != OK:
		return {}
	var out := {}
	for k in cfg.get_section_keys("save"):
		out[k] = cfg.get_value("save", k)
	return out


## Main hooks in at startup: saving on quit needs to know the world.
func attach(main: Node) -> void:
	_main = main
	_restored = false
	_job = {}
	_autosave_left = AUTOSAVE_SECONDS
	continuing = false
	_engine = {}
	_pending = {}
	play_seconds = 0.0
	if not main.tree_exiting.is_connected(_on_main_exiting):
		main.tree_exiting.connect(_on_main_exiting)


## Whether Main should start from the save rather than a fresh world.
func wants_load(slot := "slot0") -> bool:
	if new_journey or not has_save(slot):
		return false
	return force_load or Shot.args.has("continue") or not _dev_run()


# --- Saving ---------------------------------------------------------------------------------------

## Writes everything now (blocking: the GPU copies and the compression happen in this call). Used on
## quit; autosaves go through autosave(). Returns false when there is nothing to save.
func save(slot := "slot0") -> bool:
	if not _can_save():
		return false
	_cancel_job()
	var t0 := Time.get_ticks_usec()
	var textures := {}
	var rids := _texture_rids()
	# The project renders on the main thread (thread model "safe"), so this runs right here, synchronously.
	RenderingServer.call_on_render_thread(func() -> void:
		var rd := RenderingServer.get_rendering_device()
		for key in rids:
			var faces: Array = []
			for f in 6:
				faces.append(rd.texture_get_data(rids[key], f))
			textures[key] = faces)
	if textures.size() != rids.size():
		push_warning("SaveGame: the GPU world could not be read synchronously; not saved")
		return false
	var err := _write(_dir(slot), _meta(), _gather(), textures)
	if err == OK:
		err = _swap_in(slot)
	print("SaveGame: saved %s in %d ms (%s)" % [slot, (Time.get_ticks_usec() - t0) / 1000, error_string(err)])
	Perf.since(&"~save.sync", t0)
	if err == OK:
		saved.emit(slot)
	return err == OK


## Starts a save that spreads over a few frames (the simulation holds still meanwhile) and finishes on a
## worker thread. `saved` fires when it is on disk.
func autosave(slot := "slot0") -> bool:
	if not _can_save() or not _job.is_empty():
		return false
	var world: WorldSim = _main.world
	var job := {slot = slot, stage = &"capture", meta = _meta(), state = _gather(), rids = _texture_rids(),
		textures = {}, next = 0, left = 0, task = -1, t0 = Time.get_ticks_msec(), was_paused = world.paused}
	job.left = job.rids.size() * 6
	world.paused = true
	_job = job
	_show_glyph(true)
	return true


func _process(delta: float) -> void:
	if _main == null or not is_instance_valid(_main):
		return
	var playing: bool = not _main.title_mode and not get_tree().paused and _main.get("world") != null
	if playing:
		play_seconds += delta
		_autosave_left -= delta
		if _autosave_left <= 0.0 and _job.is_empty():
			_autosave_left = AUTOSAVE_SECONDS
			autosave()
	if not _job.is_empty():
		_step_job()


## One cubemap's faces are requested per frame; the bytes arrive a frame or two later.
func _step_job() -> void:
	var job := _job
	if job.stage == &"capture":
		var keys: Array = job.rids.keys()
		if job.next < keys.size():
			var key: String = keys[job.next]
			job.next += 1
			job.textures[key] = [null, null, null, null, null, null]
			var rid: RID = job.rids[key]
			RenderingServer.call_on_render_thread(func() -> void:
				var rd := RenderingServer.get_rendering_device()
				for f in 6:
					rd.texture_get_data_async(rid, f, _on_captured.bind(job, key, f)))
		elif job.left <= 0:
			(_main.world as WorldSim).paused = job.was_paused
			job.stage = &"write"
			# The worker writes only into `result` (the main thread keeps reading `job`).
			var result := {}
			job.result = result
			var dir := _dir(job.slot)
			var meta: Dictionary = job.meta
			var state: Dictionary = job.state
			var textures: Dictionary = job.textures
			job.task = WorkerThreadPool.add_task(func() -> void:
				result.err = _write(dir, meta, state, textures), false, "save")
	elif job.stage == &"write" and WorkerThreadPool.is_task_completed(job.task):
		WorkerThreadPool.wait_for_task_completion(job.task)
		_job = {}
		var err: Error = job.result.get("err", FAILED)
		if err == OK:
			err = _swap_in(job.slot)
		print("SaveGame: autosaved %s in %d ms (%s)" % [job.slot, Time.get_ticks_msec() - job.t0, error_string(err)])
		_show_glyph(false)
		if err == OK:
			saved.emit(job.slot)


func _on_captured(bytes: PackedByteArray, job: Dictionary, key: String, face: int) -> void:
	job.textures[key][face] = bytes
	job.left -= 1


func _cancel_job() -> void:
	if _job.is_empty():
		return
	if _job.task >= 0:
		WorkerThreadPool.wait_for_task_completion(_job.task)
	elif _main and is_instance_valid(_main) and _main.get("world"):
		(_main.world as WorldSim).paused = _job.was_paused
	_job = {}
	_show_glyph(false)


func _texture_rids() -> Dictionary:
	var data: PlanetData = _main.data
	var out := {height = data.height_rid(), surface = data.surface_rid()}
	out.merge((_main.world as WorldSim).state_textures())
	return out


## Everything but the textures: the engine's own bits and every registered system's save_state().
func _gather() -> Dictionary:
	_prune()
	var m := _main
	var cam: PlanetCamera = m.camera
	var sky: TimeOfDay = m.sky
	var engine := {
		version = VERSION, face_size = PlanetData.FACE_SIZE, seed = (m.data as PlanetData).seed,
		play_seconds = play_seconds, time = sky.time, season = sky.season,
		camera = {focus = cam._focus_goal, heading = cam._heading_goal, altitude = cam._altitude_goal, tilt = cam._tilt_goal},
		world = (m.world as WorldSim).save_state(),
	}
	var hero: Node3D = m.get("heroine")
	if hero:
		engine.hero = {dir = hero.get("dir"), facing = hero.get("facing"), idle = hero.get("_idle_spot")}
	var site: Node = m.get("site")
	if site:
		engine.site = &"awake" if site.get("state") == &"awakening" else site.get("state")
		# Where it stands: pick_spot() runs on the changed land at the next start and could choose another hill.
		engine.site_dir = m.get("site_dir")
	var caster: Node = m.get("caster")
	if caster and not _systems.values().has(caster):
		engine.mana = caster.get("mana")
	var systems := {}
	for key in _systems:
		var n: Node = _systems[key]
		if n.has_method("save_state"):
			systems[key] = n.call("save_state")
	var mission: Node = m.get("mission")
	if mission and not _systems.values().has(mission) and mission.has_method("save_state"):
		systems["mission"] = mission.call("save_state")
	# States from the save that no system has claimed yet (the mission before the descent) carry over.
	for key in _pending:
		if not systems.has(key):
			systems[key] = _pending[key]
	return {engine = engine, systems = systems}


func _meta() -> Dictionary:
	var m := _main
	var sky: TimeOfDay = m.sky
	var tribe: Node = m.get("tribe")
	return {version = VERSION, saved_at = int(Time.get_unix_time_from_system()), play_seconds = play_seconds,
		seed = (m.data as PlanetData).seed, hour = sky.local_hour(m.oasis_dir), season = sky.season,
		people = (tribe.get("_agents") as Array).size() if tribe and tribe.get("_agents") is Array else 0,
		life = (m.data as PlanetData).life_fraction}


## Writes a complete save into <dir>.new/ (thread-safe: files only).
static func _write(dir: String, meta: Dictionary, state: Dictionary, textures: Dictionary) -> Error:
	var tmp := dir.trim_suffix("/") + ".new/"
	DirAccess.make_dir_recursive_absolute(tmp)
	var cfg := ConfigFile.new()
	for k in meta:
		cfg.set_value("save", k, meta[k])
	var err := cfg.save(tmp + "meta.cfg")
	if err != OK:
		return err
	var f := FileAccess.open_compressed(tmp + "state.bin", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return FileAccess.get_open_error()
	f.store_var(state)
	f.close()
	f = FileAccess.open_compressed(tmp + "world.bin", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return FileAccess.get_open_error()
	f.store_var({version = VERSION, face_size = PlanetData.FACE_SIZE, names = textures.keys()})
	for key in textures:
		f.store_var(key)
		for face in textures[key]:
			f.store_var(face)
	err = f.get_error()
	f.close()
	return err


## Replaces <slot>/ with the finished <slot>.new/.
func _swap_in(slot: String) -> Error:
	var base := ProjectSettings.globalize_path(_dir(slot)).trim_suffix("/")
	var old := base + ".old"
	if DirAccess.dir_exists_absolute(old):
		_remove_dir(old)
	if DirAccess.dir_exists_absolute(base):
		var e := DirAccess.rename_absolute(base, old)
		if e != OK:
			return e
	var err := DirAccess.rename_absolute(base + ".new", base)
	if DirAccess.dir_exists_absolute(old):
		_remove_dir(old)
	return err


static func _remove_dir(path: String) -> void:
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


func _on_main_exiting() -> void:
	# Quitting, or leaving for the title: keep the journey (unless the window close just did).
	if skip_quit_save:
		skip_quit_save = false
	elif Time.get_ticks_msec() - _quit_saved_msec > 2000:
		save()
	_cancel_job()
	_main = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and _main and is_instance_valid(_main):
		if save():
			_quit_saved_msec = Time.get_ticks_msec()


func _can_save() -> bool:
	if _main == null or not is_instance_valid(_main) or _dev_run() and not _dev_saves():
		return false
	if _main.get("world") == null or _main.get("caster") == null or not (_main.data as PlanetData).is_ready():
		return false
	return not _main.title_mode


## Dev runs (screenshots, presets, tests) neither load nor save unless asked to.
static func _dev_run() -> bool:
	for a in ["shot", "view", "perf-run", "sim-test", "demo", "camera-test", "save-test", "intro"]:  # M8 opening: --intro
		if Shot.args.has(a):
			return true
	return false


static func _dev_saves() -> bool:
	return Shot.args.has("save") or Shot.args.has("save-test") or Shot.args.has("continue")


## Dev runs (harnesses with --save or --continue) keep their own slots: a test must never replace the player's
## journey (the swap below deletes the old save for good).
static func _dir(slot: String) -> String:
	return ROOT + ("dev_" if _dev_run() else "") + slot + "/"


# --- Loading --------------------------------------------------------------------------------------

## Reads the save's state now and starts reading its world on a worker thread. Returns the world's seed,
## or NAN when the save can't be used (Main then starts fresh).
func begin_load(slot := "slot0") -> float:
	var f := FileAccess.open_compressed(_dir(slot) + "state.bin", FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return NAN
	var st: Variant = f.get_var()
	if typeof(st) != TYPE_DICTIONARY or int(st.get("engine", {}).get("version", -1)) != VERSION \
			or int(st.engine.get("face_size", 0)) != PlanetData.FACE_SIZE:
		push_warning("SaveGame: %s is from another version; starting fresh" % slot)
		return NAN
	_engine = st.engine
	_pending = (st.systems as Dictionary).duplicate()
	play_seconds = float(_engine.get("play_seconds", 0.0))
	_read = {path = _dir(slot) + "world.bin"}
	_read_task = WorkerThreadPool.add_task(_read_world.bind(_read), false, "load world")
	continuing = true
	return float(_engine.seed)


static func _read_world(out: Dictionary) -> void:
	var f := FileAccess.open_compressed(out.path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	var header: Dictionary = f.get_var()
	var textures := {}
	for i in (header.names as Array).size():
		var key: String = f.get_var()
		var faces: Array = []
		for face in 6:
			faces.append(f.get_var())
		textures[key] = faces
	out.textures = textures


## Puts the saved planet in place: PlanetData's height and surface (GPU and CPU copy). Call as soon as
## PlanetData is generated, before the terrain, the simulation and Scatter are built on it.
func restore_world(data: PlanetData) -> bool:
	if _read_task < 0:
		return false
	WorkerThreadPool.wait_for_task_completion(_read_task)
	_read_task = -1
	var tex: Dictionary = _read.get("textures", {})
	_read = {}
	if not tex.has("height") or not tex.has("surface"):
		push_warning("SaveGame: the saved world can't be read; starting fresh")
		continuing = false
		_engine = {}
		_pending = {}
		return false
	data.restore(tex.height, tex.surface, tex.get("surface2", []))
	_sim = tex
	return true


## Where the sacred site stood in the save being continued (Vector3.ZERO: none saved, pick a spot).
func saved_site_dir() -> Vector3:
	if not continuing:
		return Vector3.ZERO
	var d: Variant = _engine.get("site_dir", Vector3.ZERO)
	return d if d is Vector3 else Vector3.ZERO


## Hands WorldSim the saved simulation cubemaps, clock and effects (before world.setup()).
func restore_sim(world: WorldSim) -> void:
	if _sim.is_empty():
		return
	var w: Dictionary = _engine.get("world", {})
	world.restore = {textures = _sim, clock = w.get("clock", 0.0), step = w.get("step", 0), effects = w.get("effects", [])}
	world.paused = hold_world
	_sim = {}


## A system Main creates late (the mission director) gets its saved state before it starts.
func restore_system(key: String, node: Node) -> void:
	if _pending.has(key) and node.has_method("load_state"):
		node.call("load_state", _pending[key])
		_pending.erase(key)


var _sim := {}


## Gives the restored state to the settlement and every registered system. Main calls it once the
## village, the tribe, Liora and the site exist (after the tribe is populated).
func load_into(main: Node, slot := "slot0") -> bool:
	_main = main
	if not continuing:
		return false
	var hero: Node3D = main.get("heroine")
	var h: Dictionary = _engine.get("hero", {})
	if hero and not h.is_empty():
		hero.call("place", h.dir, h.facing)
		if h.get("idle") is Vector3 and (h.idle as Vector3) != Vector3.ZERO:
			hero.call("set_idle_spot", h.idle)
	var site: Node = main.get("site")
	if site and _engine.has("site") and site.get("state") != _engine.site:
		site.call("set_state", _engine.site)
	var caster: Node = main.get("caster")
	if caster and _engine.has("mana"):
		caster.set("mana", _engine.mana)
	_restored = true
	_prune()
	for key in _systems.keys():
		_give(key)
	if not main.title_mode:
		apply_view(main, true)
	loaded.emit(slot)
	return true


## The hour, the season and the camera as they were (`snap`: there at once, else the camera flies there).
func apply_view(main: Node, snap := false) -> void:
	if _engine.is_empty():
		return
	var sky: TimeOfDay = main.sky
	sky.time = float(_engine.time)
	sky.season = float(_engine.season)
	var c: Dictionary = _engine.camera
	var cam: PlanetCamera = main.camera
	cam.look_from(c.focus, c.altitude, c.heading, c.tilt)
	if snap:
		cam.snap()


func _give(key: String) -> void:
	var node: Variant = _systems.get(key)
	if node == null or not is_instance_valid(node) or not _pending.has(key):
		return
	if node.has_method("load_state"):
		node.call("load_state", _pending[key])
	_pending.erase(key)


## New Journey on the title: start again with a fresh world (the save is overwritten by the next save).
func start_new_journey() -> void:
	new_journey = true
	continuing = false
	_engine = {}
	_pending = {}
	play_seconds = 0.0
	await LoadingScreen.cover("A new journey")
	get_tree().reload_current_scene()


## True once after start_new_journey(): Main then begins the descent without waiting on the title (and
## from then on, the new journey's own saves load as usual).
func consume_new_journey() -> bool:
	if new_journey:
		new_journey = false
		return true
	return false


# --- The saving glyph -----------------------------------------------------------------------------

## A small ember and "Saving" in the lower right while an autosave runs.
func _show_glyph(on: bool) -> void:
	if Shot.active():
		return
	if _glyph == null or not is_instance_valid(_glyph):
		if not on:
			return
		var layer := CanvasLayer.new()
		layer.layer = 90
		layer.add_to_group(&"persistent_ui")
		add_child(layer)
		var box := HBoxContainer.new()
		box.anchor_left = 1.0
		box.anchor_right = 1.0
		box.anchor_top = 1.0
		box.anchor_bottom = 1.0
		box.offset_left = -190.0
		box.offset_right = -28.0
		box.offset_top = -64.0
		box.offset_bottom = -24.0
		box.alignment = BoxContainer.ALIGNMENT_END
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_theme_constant_override("separation", 8)
		var ember := TextureRect.new()
		ember.texture = load("res://assets/ui/menus/ember_tip.png")
		ember.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ember.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ember.custom_minimum_size = Vector2(22, 30)
		ember.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(ember)
		var label := Label.new()
		label.text = "Saving"
		label.add_theme_font_override("font", load("res://assets/fonts/CormorantGaramond-Italic.ttf"))
		label.add_theme_font_size_override("font_size", 26)
		label.add_theme_color_override("font_color", Color(0.93, 0.9, 0.84, 0.85))
		label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(label)
		layer.add_child(box)
		box.modulate.a = 0.0
		_glyph = box
	var t := _glyph.create_tween()
	if on:
		t.tween_property(_glyph, "modulate:a", 1.0, 0.4)
	else:
		# Stay a moment so it can be read, then fade.
		t.tween_interval(1.2)
		t.tween_property(_glyph, "modulate:a", 0.0, 0.8)
