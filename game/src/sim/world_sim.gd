class_name WorldSim
extends Node
## The living world: steps water, erosion, lava and the ecology on the GPU every frame, applies spell
## effects as brushes, and reads the state back for gameplay every couple of seconds.
##
## State (cubemaps, FACE_SIZE per face): height and surface (owned by PlanetData), water, sediment,
## flux, velocity (PlanetSim), lava + lava_tmp + lava flux, eco + eco_tmp (float ecology),
## surface2 (basalt, wetness, heat, lava cover), and a change snapshot.
## Shaders: erosion.glsl (water), brush.glsl, lava.glsl, eco.glsl, change.glsl.

signal started

## M7 (the plan of milestone 7): RAIN soaks (mostly soil moisture, a thin film of runoff), WETLAND makes marsh,
## ROOTBIND binds the soil. The dynamics part fills them in brush.glsl and eco.glsl.
enum Brush { WATER, LIFE, UPLIFT, LAVA, CONE, RAIN, WETLAND, ROOTBIND }

const MAX_BRUSHES := 16
const READBACK_INTERVAL := 2.0

## Simulation steps per real second (each advances STEP_DT simulated seconds), at most 4 per frame.
@export var steps_per_second := 60.0
## When > 0, run exactly this many steps every frame (demos and screenshots on slow machines).
var fixed_steps_per_frame := 0
const STEP_DT := 0.12

var data: PlanetData
var paused := false
## Nominal seconds of simulation run so far (steps / steps_per_second): use for gameplay timers that
## must stay in step with the simulation (e.g. a volcano erupting after its cone has risen).
var sim_clock := 0.0

## Textures for renderers (valid after setup).
var water_texture := TextureCubemapRD.new()
var velocity_texture := TextureCubemapRD.new()
var lava_texture := TextureCubemapRD.new()
var surface2_texture := TextureCubemapRD.new()
## M7 contract: the cover state (rgba8: marsh, roots, fertile, spare), filled by the dynamics part.
var cover_texture := TextureCubemapRD.new()

## Active effects: {type, dir, radius (rad), amount (per sim-second), time_left (s, <0 = forever)}.
var _effects: Array[Dictionary] = []
var _timers: Array[Dictionary] = []
var _accum := 0.0
var _readback_timer := 0.0
var _readback_pending := 0
var _readback := {}
var _ready_rt := false
## The readback's CPU work (float conversion, life scan, changed tiles) runs on a worker thread; the
## result is committed to PlanetData on the main thread once the task is done.
var _apply_task := -1
var _apply_rb := {}
## A saved world to start from instead of the generated one (SaveGame): {textures = {name: [6 faces of
## bytes]}, clock, step, effects}. Set before setup().
var restore := {}

# Render-thread state.
var _rd: RenderingDevice
var _water: PlanetSim
var _size := 0
var _lava: RID
var _lava_tmp: RID
var _lava_flux: RID
var _eco: RID
var _eco_tmp: RID
var _surface2: RID
var _snapshot: RID
var _brush_buf: RID
var _flags_buf: RID
var _pipes := {}   # name -> {shader, pipeline, set}


func setup(planet: PlanetData) -> void:
	data = planet
	_size = PlanetData.FACE_SIZE
	if not restore.is_empty():
		sim_clock = float(restore.get("clock", 0.0))
		for e: Dictionary in restore.get("effects", []):
			_effects.append(e.duplicate())
	RenderingServer.call_on_render_thread(_setup_rt)


## The simulation's state textures by name (render-thread RIDs), for saving. Height and surface belong to
## PlanetData; scratch textures (lava_tmp, eco_tmp, the change snapshot) are left out.
func state_textures() -> Dictionary:
	return {water = _water.water, flux = _water.flux, velocity = _water.velocity, flow = _water.flow,
		sediment_a = _water._sediment[0], sediment_b = _water._sediment[1], lava = _lava, lava_flux = _lava_flux,
		eco = _eco, surface2 = _surface2}


## Plain-data state besides the textures: the clock, the water step (which sediment buffer is current) and
## the running effects (with their ids, so systems holding an id, like springs, keep it valid). Timers
## (`after`) hold callables and are not saved.
func save_state() -> Dictionary:
	var effects: Array = []
	for e in _effects:
		effects.append(e.duplicate())
	return {clock = sim_clock, step = _water._step if _water else 0, effects = effects}


## Starts an effect. `radius_m` on the ground, `amount` per simulated second, `duration` in real
## seconds (-1 = permanent). Returns an id usable with stop_effect().
func add_effect(type: Brush, dir: Vector3, radius_m: float, amount: float, duration: float) -> int:
	var id := randi()
	_effects.append({id = id, type = type, dir = dir.normalized(), radius = radius_m / data.radius,
		amount = amount, time_left = duration, forever = duration < 0.0})
	return id


## M7 contract (dynamics fills it): grows a root bridge across water from `from_dir` to `to_dir` over
## `duration_s` simulated seconds. Returns an effect id, or -1 if no bridge can grow there.
func add_bridge(_from_dir: Vector3, _to_dir: Vector3, _width_m: float, _duration_s: float) -> int:
	return -1


## Calls `fn` once the simulation has run `seconds` more nominal seconds.
func after(seconds: float, fn: Callable) -> void:
	_timers.append({at = sim_clock + seconds, fn = fn})


func stop_effect(id: int) -> void:
	_effects = _effects.filter(func(e: Dictionary) -> bool: return e.id != id)


func effect_count(type: Brush) -> int:
	return _effects.filter(func(e: Dictionary) -> bool: return e.type == type and e.forever).size()


func _process(delta: float) -> void:
	if not _ready_rt or paused:
		return
	_accum = minf(_accum + delta * steps_per_second, 4.0)
	var steps := int(_accum)
	_accum -= steps
	if fixed_steps_per_frame > 0:
		steps = fixed_steps_per_frame
	# Effects tick in real time; brushes only apply while steps run.
	var brushes := PackedFloat32Array()
	for e in _effects:
		var d: Vector3 = e.dir
		brushes.append_array([d.x, d.y, d.z, e.radius, float(e.type), e.amount, 0.0, 0.0])
		if brushes.size() >= MAX_BRUSHES * 8:
			break
	# Effects last a number of simulation steps (duration x steps_per_second), so they do the same work
	# however fast or slow the simulation runs on this machine.
	for e in _effects:
		if not e.forever:
			e.time_left -= steps / steps_per_second
	_effects = _effects.filter(func(e: Dictionary) -> bool: return e.forever or e.time_left > 0.0)
	sim_clock += steps / steps_per_second
	if not _timers.is_empty():
		var due := _timers.filter(func(t: Dictionary) -> bool: return t.at <= sim_clock)
		_timers = _timers.filter(func(t: Dictionary) -> bool: return t.at > sim_clock)
		for t in due:
			(t.fn as Callable).call()
	_readback_timer += delta
	_poll_apply()
	if not _readback_more.is_empty():
		RenderingServer.call_on_render_thread(_request_more)
	var do_readback := _readback_timer >= READBACK_INTERVAL and _readback_pending == 0 and _apply_task < 0
	if do_readback:
		_readback_timer = 0.0
	if steps > 0 or do_readback:
		RenderingServer.call_on_render_thread(_step_rt.bind(steps, brushes, do_readback))


## Frees the GPU state when the world goes (quitting to the title reloads the scene; without this every
## reload left ~250 MB of cubemaps behind). Only plain values are captured: the node is being deleted.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or _rd == null:
		return
	var rd := _rd
	var water := _water
	var sets: Array[RID] = []
	var rids: Array[RID] = []
	for p in _pipes.values():
		sets.append(p.set)
		rids.append_array([p.pipeline, p.shader])
	rids.append_array([_lava, _lava_tmp, _lava_flux, _eco, _eco_tmp, _surface2, _snapshot, _brush_buf, _flags_buf])
	# A frame later: the old scene's materials (still holding these textures for a moment) go first, or
	# they rebuild their uniform sets against freed textures.
	var tree := Engine.get_main_loop() as SceneTree
	if tree:
		tree.process_frame.connect(_free_later.bind(rd, sets, rids, water), CONNECT_ONE_SHOT)


static func _free_later(rd: RenderingDevice, sets: Array[RID], rids: Array[RID], water: PlanetSim) -> void:
	RenderingServer.call_on_render_thread(func() -> void:
		for s in sets:
			if rd.uniform_set_is_valid(s):
				rd.free_rid(s)
		for r in rids:
			if r.is_valid():
				rd.free_rid(r)
		if water:
			water.free_all())


# --- Render thread ---------------------------------------------------------------------------------

func _setup_rt() -> void:
	_rd = RenderingServer.get_rendering_device()
	_water = PlanetSim.new()
	_water.rain = 0.0
	_water.evaporate = 0.004
	_water.capacity = 0.7
	_water.dissolve = 0.25
	_water.deposit = 0.3
	_water.dt = STEP_DT
	_water.setup(_rd, data.height_rid(), _size, data.radius)
	_lava = _cube(RenderingDevice.DATA_FORMAT_R32G32_SFLOAT)
	_lava_tmp = _cube(RenderingDevice.DATA_FORMAT_R32G32_SFLOAT)
	_lava_flux = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_eco = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_eco_tmp = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_surface2 = _cube(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_snapshot = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	_brush_buf = _rd.storage_buffer_create(MAX_BRUSHES * 8 * 4)
	var regions := PlanetData.REGIONS
	_flags_buf = _rd.storage_buffer_create(6 * regions * regions * 4)

	var nb := _water.neighbors()
	var height := data.height_rid()
	var surface := data.surface_rid()
	_pipe("brush", "res://shaders/compute/brush.glsl",
		[_img(0, height), _img(1, _water.water), _img(2, _eco), _img(3, _lava), _buf(4, _brush_buf)])
	_pipe("lava", "res://shaders/compute/lava.glsl",
		[_img(0, height), _img(1, _water.water), _img(2, _lava), _img(3, _lava_tmp), _img(4, _lava_flux),
		_img(5, nb), _img(6, _surface2)])
	_pipe("eco", "res://shaders/compute/eco.glsl",
		[_img(0, _eco), _img(1, _eco_tmp), _img(2, _water.water), _img(3, _water.velocity), _img(4, _lava),
		_img(5, surface), _img(6, _surface2), _img(7, nb)])
	_pipe("change", "res://shaders/compute/change.glsl",
		[_img(0, surface), _img(1, _surface2), _img(2, height), _img(3, _snapshot), _buf(4, _flags_buf)])

	# Seed the ecology from the generated surface (or restore a saved world), and the change snapshot
	# from the start state.
	var restored := _restore_rt()
	var cl := _rd.compute_list_begin()
	if not restored:
		_run(cl, "eco", PackedFloat32Array([0, _size, STEP_DT, 0, 0, 0, 0, 0]))
	_run(cl, "change", PackedFloat32Array([_size, regions, 0, 0]))
	_rd.compute_list_end()
	_rd.buffer_clear(_flags_buf, 0, 6 * regions * regions * 4)
	_finish_setup.call_deferred()


## Uploads a saved world's textures (see `restore`). Returns false when there is nothing to restore.
func _restore_rt() -> bool:
	var tex: Dictionary = restore.get("textures", {})
	if tex.is_empty():
		return false
	var rids := state_textures()
	for key in rids:
		var faces: Array = tex.get(key, [])
		if faces.size() != 6:
			push_warning("WorldSim: the save has no '%s'; it starts empty" % key)
			continue
		for f in 6:
			_rd.texture_update(rids[key], f, faces[f])
	_water._step = int(restore.get("step", 0))
	return true


func _finish_setup() -> void:
	water_texture.texture_rd_rid = _water.water
	velocity_texture.texture_rd_rid = _water.velocity
	lava_texture.texture_rd_rid = _lava
	surface2_texture.texture_rd_rid = _surface2
	_ready_rt = true
	started.emit()


func _step_rt(steps: int, brushes: PackedFloat32Array, do_readback: bool) -> void:
	var t0 := Time.get_ticks_usec()
	var count := brushes.size() / 8
	if count > 0:
		var bytes := brushes.to_byte_array()
		_rd.buffer_update(_brush_buf, 0, bytes.size(), bytes)
	var cell := PI * 0.5 * data.radius / _size
	var cl := _rd.compute_list_begin()
	for i in steps:
		if count > 0:
			_run(cl, "brush", PackedFloat32Array([_size, STEP_DT, count, 0]))
		_water.step_into(cl)
		var lava_params := [_size, STEP_DT, cell, 0.007, 6.0, 0.9, 0.12]
		for pass_id in 3:
			_run(cl, "lava", PackedFloat32Array([pass_id] + lava_params))
		var eco_params := [_size, STEP_DT, 0.06, 0.05, 0.0015, 0.01, 0.002]
		for pass_id in [1, 2]:
			_run(cl, "eco", PackedFloat32Array([pass_id] + eco_params))
	if do_readback:
		_run(cl, "change", PackedFloat32Array([_size, PlanetData.REGIONS, 0, 0]))
	_rd.compute_list_end()
	if do_readback:
		_start_readback()
	Perf.since(&"sim.record", t0)


func _start_readback() -> void:
	_readback = {height = [], surface = [], surface2 = [], flags = PackedByteArray()}
	for k in ["height", "surface", "surface2"]:
		_readback[k].resize(6)
	_readback_pending = 19
	# Height and the change flags now; surface and surface2 on the next two frames (_request_more), so the
	# copies (6 MB per cubemap) land in three frames rather than one.
	for f in 6:
		_rd.texture_get_data_async(data.height_rid(), f, _on_layer.bind("height", f))
	_rd.buffer_get_data_async(_flags_buf, _on_flags)
	_readback_more = ["surface", "surface2"]


## The rest of a readback, one cubemap per frame (render thread).
func _request_more() -> void:
	if _readback_more.is_empty():
		return
	var k: String = _readback_more.pop_front()
	var rid := data.surface_rid() if k == "surface" else _surface2
	for f in 6:
		_rd.texture_get_data_async(rid, f, _on_layer.bind(k, f))


var _readback_more: Array = []


func _on_layer(bytes: PackedByteArray, key: String, face: int) -> void:
	var t0 := Time.get_ticks_usec()
	_readback[key][face] = bytes
	_readback_part_done()
	Perf.since(&"~readback.copy", t0)


func _on_flags(bytes: PackedByteArray) -> void:
	_readback.flags = bytes
	var n := 6 * PlanetData.REGIONS * PlanetData.REGIONS * 4
	_rd.buffer_clear(_flags_buf, 0, n)
	_readback_part_done()


func _readback_part_done() -> void:
	_readback_pending -= 1
	if _readback_pending == 0:
		_apply_readback.call_deferred(_readback.duplicate())


## The bytes are in: convert and scan them on a worker thread (they are several MB), then commit.
func _apply_readback(rb: Dictionary) -> void:
	_apply_rb = rb
	_apply_task = WorkerThreadPool.add_task(_prepare_readback.bind(rb), false, "readback")


## Worker thread: heights to floats, the life fraction and the changed tiles. Touches only `rb`.
static func _prepare_readback(rb: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var heights: Array = []
	for b in rb.height:
		heights.append((b as PackedByteArray).to_float32_array())
	rb.heights = heights
	rb.life = PlanetData.life_of(heights, rb.surface)
	var flags: PackedInt32Array = (rb.flags as PackedByteArray).to_int32_array()
	var regions: Array = []
	var r := PlanetData.REGIONS
	for i in flags.size():
		if flags[i] != 0:
			regions.append(Vector3i(i / (r * r), i % r, (i / r) % r))
	rb.regions = regions
	rb.worker_usec = Time.get_ticks_usec() - t0


## Main thread: once the worker is done, swap the new arrays in and tell everyone (Scatter queues tiles).
func _poll_apply() -> void:
	if _apply_task < 0 or not WorkerThreadPool.is_task_completed(_apply_task):
		return
	WorkerThreadPool.wait_for_task_completion(_apply_task)
	_apply_task = -1
	var rb := _apply_rb
	_apply_rb = {}
	var t0 := Time.get_ticks_usec()
	Perf.add(&"readback.worker(bg)", rb.get("worker_usec", 0))
	data.commit_readback(rb.heights, rb.surface, rb.surface2, rb.life)
	t0 = Perf.since(&"readback.commit", t0)
	var regions: Array = rb.regions
	Perf.event("refresh %d tiles" % regions.size())
	data.refreshed.emit(regions)
	Perf.since(&"refreshed.emit", t0)


## Dev: water depth per face, read synchronously (render thread). Slow; tests only.
func debug_read_water() -> Array:
	var out := []
	var done := [false]
	RenderingServer.call_on_render_thread(func() -> void:
		for f in 6:
			out.append(_rd.texture_get_data(_water.water, f).to_float32_array())
		var lv := []
		for f in 6:
			lv.append(_rd.texture_get_data(_lava, f).to_float32_array())
		out.append(lv)
		var hv := []
		for f in 6:
			hv.append(_rd.texture_get_data(data.height_rid(), f).to_float32_array())
		out.append(hv)
		done[0] = true)
	while not done[0]:
		await get_tree().process_frame
	return out


# --- Helpers ---------------------------------------------------------------------------------------

func _cube(format: int) -> RID:
	var fmt := RDTextureFormat.new()
	fmt.width = _size
	fmt.height = _size
	fmt.array_layers = 6
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_CUBE
	fmt.format = format
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	var tex := _rd.texture_create(fmt, RDTextureView.new())
	_rd.texture_clear(tex, Color(0, 0, 0, 0), 0, 1, 0, 6)
	return tex


func _img(binding: int, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(tex)
	return u


func _buf(binding: int, buf: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(buf)
	return u


func _pipe(name: String, path: String, uniforms: Array) -> void:
	var file: RDShaderFile = load(path)
	var spirv := file.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("%s: %s" % [path, spirv.compile_error_compute])
		return
	var shader := _rd.shader_create_from_spirv(spirv, name)
	_pipes[name] = {
		shader = shader,
		pipeline = _rd.compute_pipeline_create(shader),
		set = _rd.uniform_set_create(uniforms, shader, 0),
	}


func _run(cl: int, name: String, params: PackedFloat32Array) -> void:
	var p: Dictionary = _pipes.get(name, {})
	if p.is_empty():
		return
	var push := params.to_byte_array()
	# Push constants are padded to 16 bytes.
	while push.size() % 16 != 0:
		push.append(0)
	_rd.compute_list_bind_compute_pipeline(cl, p.pipeline)
	_rd.compute_list_bind_uniform_set(cl, p.set, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, _size / 8, _size / 8, 6)
	_rd.compute_list_add_barrier(cl)
