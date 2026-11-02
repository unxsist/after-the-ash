class_name PlanetSim
extends RefCounted
## Water and erosion on the planet's cube-sphere grid (shaders/compute/erosion.glsl). All state lives
## in cubemaps on the main RenderingDevice, next to the planet's height map, which it edits in place.
## Used at world generation to pre-erode the terrain; the same passes will run live for rain spells.
## Every method must run on the render thread.

enum Pass { NEIGHBORS, RAIN, FLUX, WATER, ERODE, ADVECT, THERMAL }

var size := 512
var radius := 400.0
## Physical parameters (meters, seconds).
var dt := 0.12
var rain := 0.012
var capacity := 0.9
var dissolve := 0.35
var deposit := 0.25
var evaporate := 0.025
var talus_deg := 42.0
## Thermal slumping. Off for now: its in-place update races between neighbours and terraces slopes.
var thermal := false

var water: RID
var flux: RID
var velocity: RID
var flow: RID

var _rd: RenderingDevice
var _height: RID
var _sediment: Array[RID] = []
var _neighbors: RID
var _shader: RID
var _pipeline: RID
var _sampler: RID
var _sets: Array[RID] = []
var _step := 0


func setup(rd: RenderingDevice, height_cube: RID, face_size: int, planet_radius: float) -> void:
	_rd = rd
	_height = height_cube
	size = face_size
	radius = planet_radius
	water = _cube(RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	flux = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	velocity = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	flow = _cube(RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	_sediment = [_cube(RenderingDevice.DATA_FORMAT_R32_SFLOAT), _cube(RenderingDevice.DATA_FORMAT_R32_SFLOAT)]
	_neighbors = _cube(RenderingDevice.DATA_FORMAT_R32G32B32A32_UINT, false)
	var file: RDShaderFile = load("res://shaders/compute/erosion.glsl")
	var spirv := file.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("erosion.glsl: " + spirv.compile_error_compute)
		return
	_shader = rd.shader_create_from_spirv(spirv, "erosion")
	_pipeline = rd.compute_pipeline_create(_shader)
	var ss := RDSamplerState.new()
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_sampler = rd.sampler_create(ss)
	# Set 0 works on sediment A (reads B when advecting); set 1 the other way round.
	_sets = [_make_set(_sediment[0], _sediment[1]), _make_set(_sediment[1], _sediment[0])]
	var cl := rd.compute_list_begin()
	_dispatch(cl, Pass.NEIGHBORS, 0)
	rd.compute_list_end()


## Runs `iterations` full simulation steps in one compute list.
func run(iterations: int) -> void:
	var cl := _rd.compute_list_begin()
	for i in iterations:
		step_into(cl)
	_rd.compute_list_end()


## Dispatches one water and erosion step into an open compute list (used by the live WorldSim).
func step_into(cl: int) -> void:
	var a := _step % 2
	for pass_id in [Pass.RAIN, Pass.FLUX, Pass.WATER, Pass.ERODE]:
		_dispatch(cl, pass_id, a)
	_dispatch(cl, Pass.ADVECT, 1 - a)
	if thermal and _step % 4 == 0:
		_dispatch(cl, Pass.THERMAL, a)
	_step += 1


func neighbors() -> RID:
	return _neighbors


## Accumulated discharge per texel (how much water ran through it), for painting riverbeds.
func read_flow(face: int) -> PackedFloat32Array:
	return _rd.texture_get_data(flow, face).to_float32_array()


func free_all() -> void:
	# Uniform sets go by themselves when a texture they use is freed: free only the ones still there.
	for s in _sets:
		if _rd.uniform_set_is_valid(s):
			_rd.free_rid(s)
	_sets.clear()
	for rid in [_pipeline, _shader, _sampler, water, flux, velocity, flow, _neighbors] + _sediment:
		if rid.is_valid():
			_rd.free_rid(rid)


func _dispatch(cl: int, pass_id: int, set_index: int) -> void:
	var cell := PI * 0.5 * radius / size
	var talus := tan(deg_to_rad(talus_deg)) * cell
	var push := PackedFloat32Array([pass_id, size, dt, rain, capacity, dissolve, deposit, evaporate,
		cell, radius, talus, float(_step % 97)]).to_byte_array()
	_rd.compute_list_bind_compute_pipeline(cl, _pipeline)
	_rd.compute_list_bind_uniform_set(cl, _sets[set_index], 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, size / 8, size / 8, 6)
	_rd.compute_list_add_barrier(cl)


func _make_set(sediment: RID, sediment_prev: RID) -> RID:
	var u: Array[RDUniform] = []
	var images := [_height, water, sediment, null, flux, velocity, _neighbors, flow]
	for b in images.size():
		var uni := RDUniform.new()
		uni.binding = b
		if b == 3:
			uni.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
			uni.add_id(_sampler)
			uni.add_id(sediment_prev)
		else:
			uni.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
			uni.add_id(images[b])
		u.append(uni)
	return _rd.uniform_set_create(u, _shader, 0)


func _cube(format: int, sampled := true) -> RID:
	var fmt := RDTextureFormat.new()
	fmt.width = size
	fmt.height = size
	fmt.array_layers = 6
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_CUBE
	fmt.format = format
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	if sampled:
		fmt.usage_bits |= RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var tex := _rd.texture_create(fmt, RDTextureView.new())
	_rd.texture_clear(tex, Color(0, 0, 0, 0), 0, 1, 0, 6)
	return tex
