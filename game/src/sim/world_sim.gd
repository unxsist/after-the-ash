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

enum Brush { WATER, LIFE, UPLIFT, LAVA, CONE }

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

## Active effects: {type, dir, radius (rad), amount (per sim-second), time_left (s, <0 = forever)}.
var _effects: Array[Dictionary] = []
var _timers: Array[Dictionary] = []
var _accum := 0.0
var _readback_timer := 0.0
var _readback_pending := 0
var _readback := {}
var _ready_rt := false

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
	RenderingServer.call_on_render_thread(_setup_rt)


## Starts an effect. `radius_m` on the ground, `amount` per simulated second, `duration` in real
## seconds (-1 = permanent). Returns an id usable with stop_effect().
func add_effect(type: Brush, dir: Vector3, radius_m: float, amount: float, duration: float) -> int:
	var id := randi()
	_effects.append({id = id, type = type, dir = dir.normalized(), radius = radius_m / data.radius,
		amount = amount, time_left = duration, forever = duration < 0.0})
	return id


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
	var do_readback := _readback_timer >= READBACK_INTERVAL and _readback_pending == 0
	if do_readback:
		_readback_timer = 0.0
	if steps > 0 or do_readback:
		RenderingServer.call_on_render_thread(_step_rt.bind(steps, brushes, do_readback))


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

	# Seed the ecology from the generated surface, and the change snapshot from the start state.
	var cl := _rd.compute_list_begin()
	_run(cl, "eco", PackedFloat32Array([0, _size, STEP_DT, 0, 0, 0, 0, 0]))
	_run(cl, "change", PackedFloat32Array([_size, regions, 0, 0]))
	_rd.compute_list_end()
	_rd.buffer_clear(_flags_buf, 0, 6 * regions * regions * 4)
	_finish_setup.call_deferred()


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
	var tex := {height = data.height_rid(), surface = data.surface_rid(), surface2 = _surface2}
	for k in tex:
		for f in 6:
			_rd.texture_get_data_async(tex[k], f, _on_layer.bind(k, f))
	_rd.buffer_get_data_async(_flags_buf, _on_flags)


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


func _apply_readback(rb: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	Perf.event("readback")
	var heights: Array = []
	for b in rb.height:
		heights.append((b as PackedByteArray).to_float32_array())
	t0 = Perf.since(&"~readback.convert", t0)
	data.apply_readback(heights, rb.surface, rb.surface2)
	t0 = Perf.since(&"~readback.lifescan", t0)
	var flags: PackedInt32Array = (rb.flags as PackedByteArray).to_int32_array()
	var regions: Array = []
	var r := PlanetData.REGIONS
	for i in flags.size():
		if flags[i] != 0:
			regions.append(Vector3i(i / (r * r), i % r, (i / r) % r))
	Perf.event("refresh %d tiles" % regions.size())
	data.refreshed.emit(regions)
	Perf.since(&"~refreshed.emit", t0)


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
