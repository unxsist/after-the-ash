class_name AtmosphereEffect
extends CompositorEffect
## Atmospheric scattering and volumetric clouds over the rendered frame (shaders/compute/atmosphere.glsl).
## It needs the depth buffer, so it runs after transparent geometry. M7 light: three compute passes, a
## small transmittance table (the air's transmittance toward the sun by altitude and sun angle, so no step
## marches to the sun through the air), the clouds at a reduced resolution (`cloud_div`, then a temporal resolve
## against their own history), and a
## full-resolution composite that also applies Godot's SSAO to the planet's emission-based sky light,
## contact shadows and the moonlit sky. The quality preset sets the costs (TimeOfDay, from GameSettings).

## Planet geometry (meters).
var planet_radius := 400.0
var atmosphere_height := 150.0
var cloud_bottom := 82.0
var cloud_top := 124.0
## Scattering. A small planet needs much denser "air" than Earth to look like it has a sky.
var rayleigh := Vector3(0.0046, 0.0108, 0.0265) * 0.26
var rayleigh_height := 42.0
var mie := 0.0022
var mie_height := 9.0
var mie_g := 0.78
var sun_intensity := 14.0
var sun_direction := Vector3(0, 0.5, 1).normalized()
var moon_direction := Vector3(0, -0.5, -1).normalized()
## Clouds.
var clouds_enabled := true
var cloud_coverage := 0.45
var cloud_density := 0.05
var cloud_shape_scale := 1.0 / 190.0
var cloud_detail_scale := 1.0 / 17.0
## M8 world: the grade (TimeOfDay sets it per hour): tints of the shadows and the lights, and the luminance range
## between them (see the composite in atmosphere.glsl).
var grade_shadow := Color(1, 1, 1)
var grade_light := Color(1, 1, 1)
var grade_range := Vector2(0.02, 0.9)
## How overcast the sky is at the camera's focus (0..1, TimeOfDay): a storm's grey veil over the whole sky.
var overcast := 0.0
## M8 integration: 1 lets clouds press up against the lens, for a camera that flies through them (the opening's
## descent); 0 keeps them clear of a camera in the cloud layer, so the player can see.
var cloud_press := 0.0
## M8 integration: a bank of cloud over focus_point: x = its angular radius (rad), y = its coverage (0 = none).
var cloud_bank := Vector2.ZERO
var cloud_wind := Vector3.ZERO
var weather_rotation := 0.0
var cloud_steps := 96
var atmosphere_steps := 14
## M7 light, per quality preset: the cloud pass's resolution divisor (1, 2 or 4), light steps toward the
## sun, multiple-scattering octaves (1-3), contact-shadow steps (0 = off), how strongly SSAO darkens the
## sky light (0 = off), the light-shaft samples (0 = off) and the sun's light on the ground (for the
## contact shadows' and AO's estimate of how much of a pixel's light is direct sunlight).
var cloud_div := 2
var cloud_light_steps := 5
var cloud_octaves := 2
var contact_steps := 0
var ao_strength := 0.0
var shaft_samples := 40
var sun_light := Vector3(1.3, 1.26, 1.2)
## The moonlit sky's brightness (the sun's is sun_intensity).
var moon_sky_intensity := 0.055
## Dev: GPU timestamps around the passes (read with RenderingDevice.get_captured_timestamp_*).
var measure := false
var star_veil := 25.0
var debug_view := 0
## The point the camera looks at, and how much clouds clear in front of it (0..1).
var focus_point := Vector3.ZERO
var focus_clear := 0.0
## M8 sacred: an awake site opens the sky around its column of light: xyz = unit direction, w = strength (0..1).
var clearing := Vector4.ZERO
## M8 sacred: its column of light, drawn with the sky: xyz = foot (world), w = intensity; how high it reaches now and where it has faded out by (m).
var beam := Vector4.ZERO
var beam_top := 0.0
var beam_fade := 620.0
## M8 sacred: where the echo hangs in the sky: xyz = position, w = radius (0 = none). Only clouds nearer than it cover it.
var echo_sphere := Vector4.ZERO
## Up to 4 storm clouds: {dir: Vector3, radius: float (rad), intensity: float}.
var storms: Array = []
## Natural showers (Weather); merged with `storms`, at most 4 in total.
var natural_storms: Array = []
## M8 integration: the low dark bank over the ash wind's front (AshWindFx), a storm with no rain: {dir, radius, intensity,
## flash = -1}. Empty = none. A negative flash marks it dry (no rainbow, no lightning).
var ash_storm := {}
## Light shafts (crepuscular rays) toward the sun.
var shafts_enabled := true
var shaft_intensity := 0.9

## Weather cubemap (R = cloud coverage, G = cloud height) for other shaders, e.g. terrain cloud shadows.
var weather_texture := TextureCubemapRD.new()
var shape_texture := Texture3DRD.new()
var weather_seed := 3.0

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _cloud_shader: RID
var _cloud_pipeline: RID
var _cloud_tex: RID
var _cloud_aux: RID
var _cloud_size := Vector2i.ZERO
## The clouds' temporal resolve: two textures that swap, last frame's camera, and whether the history is usable.
var _resolve_shader: RID
var _resolve_pipeline: RID
var _cloud_hist: Array[RID] = [RID(), RID()]
var _hist_i := 0
var _hist_valid := false
var _prev_view_proj := Projection()
const CLOUD_HISTORY_WEIGHT := 0.88
var _white: RID
var _lut_shader: RID
var _lut_pipeline: RID
var _lut: RID
var _clamp: RID
var _ubo: RID
var _shape: RID
var _detail: RID
var _weather: RID
var _linear: RID
var _nearest: RID
var _frame := 0
var _shaft_shader: RID
var _shaft_pipeline: RID
var _shaft_tex: RID
var _shaft_size := Vector2i.ZERO


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	RenderingServer.call_on_render_thread(_initialize)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_pipeline, _shader, _cloud_pipeline, _cloud_shader, _cloud_tex, _cloud_aux, _white, _ubo,
				_resolve_pipeline, _resolve_shader, _cloud_hist[0], _cloud_hist[1],
				_lut_pipeline, _lut_shader, _lut, _clamp,
				_shape, _detail, _weather, _linear, _nearest, _shaft_pipeline, _shaft_shader, _shaft_tex]:
			if rid.is_valid():
				_rd.free_rid(rid)


func _initialize() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	var file: RDShaderFile = load("res://shaders/compute/atmosphere.glsl")
	var spirv := file.get_spirv(&"composite")
	var cspirv := file.get_spirv(&"clouds")
	var tspirv := file.get_spirv(&"transmittance")
	var rspirv := file.get_spirv(&"cloud_resolve")
	for sp in [spirv, cspirv, tspirv, rspirv]:
		if sp == null or sp.compile_error_compute != "":
			push_error("atmosphere.glsl: " + (sp.compile_error_compute if sp else "a version is missing"))
			return
	_lut_shader = _rd.shader_create_from_spirv(tspirv, "atmosphere_transmittance")
	_lut_pipeline = _rd.compute_pipeline_create(_lut_shader)
	var lf := RDTextureFormat.new()
	lf.width = 128
	lf.height = 64
	lf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	lf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_lut = _rd.texture_create(lf, RDTextureView.new())
	var sc := RDSamplerState.new()
	sc.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sc.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_clamp = _rd.sampler_create(sc)
	_shader = _rd.shader_create_from_spirv(spirv, "atmosphere")
	_pipeline = _rd.compute_pipeline_create(_shader)
	_cloud_shader = _rd.shader_create_from_spirv(cspirv, "atmosphere_clouds")
	_cloud_pipeline = _rd.compute_pipeline_create(_cloud_shader)
	_resolve_shader = _rd.shader_create_from_spirv(rspirv, "atmosphere_cloud_resolve")
	_resolve_pipeline = _rd.compute_pipeline_create(_resolve_shader)
	var wf := RDTextureFormat.new()
	wf.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	wf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	_white = _rd.texture_create(wf, RDTextureView.new(), [PackedByteArray([255, 255, 255, 255])])
	_ubo = _rd.uniform_buffer_create(_params(Projection(), Transform3D(), Vector2i.ONE).size())

	var ss := RDSamplerState.new()
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	ss.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	ss.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	_linear = _rd.sampler_create(ss)
	var sn := RDSamplerState.new()
	_nearest = _rd.sampler_create(sn)

	_shape = _make_noise(128, 4.0, false)
	_detail = _make_noise(32, 2.0, true)
	var sfile: RDShaderFile = load("res://shaders/compute/light_shafts.glsl")
	_shaft_shader = _rd.shader_create_from_spirv(sfile.get_spirv(), "light_shafts")
	_shaft_pipeline = _rd.compute_pipeline_create(_shaft_shader)
	_weather = _make_weather(256)
	weather_texture.set_deferred("texture_rd_rid", _weather)
	shape_texture.set_deferred("texture_rd_rid", _shape)


func _make_noise(size: int, freq: float, detail: bool) -> RID:
	var fmt := RDTextureFormat.new()
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	fmt.width = size
	fmt.height = size
	fmt.depth = size
	fmt.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	var tex := _rd.texture_create(fmt, RDTextureView.new())
	var file: RDShaderFile = load("res://shaders/compute/cloud_noise.glsl")
	var shader := _rd.shader_create_from_spirv(file.get_spirv(), "cloud_noise")
	var pipeline := _rd.compute_pipeline_create(shader)
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = 0
	u.add_id(tex)
	var uset := _rd.uniform_set_create([u], shader, 0)
	var push := PackedFloat32Array([size, freq, 1.0 if detail else 0.0, 0.0]).to_byte_array()
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	var g := size / 8
	_rd.compute_list_dispatch(cl, g, g, g)
	_rd.compute_list_end()
	_rd.free_rid(uset)
	_rd.free_rid(pipeline)
	_rd.free_rid(shader)
	return tex


func _make_weather(size: int) -> RID:
	var fmt := RDTextureFormat.new()
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_CUBE
	fmt.width = size
	fmt.height = size
	fmt.array_layers = 6
	fmt.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	var tex := _rd.texture_create(fmt, RDTextureView.new())
	var file: RDShaderFile = load("res://shaders/compute/weather_gen.glsl")
	var shader := _rd.shader_create_from_spirv(file.get_spirv(), "weather_gen")
	var pipeline := _rd.compute_pipeline_create(shader)
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = 0
	u.add_id(tex)
	var uset := _rd.uniform_set_create([u], shader, 0)
	var push := PackedFloat32Array([size, weather_seed, 0.0, 0.0]).to_byte_array()
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, size / 8, size / 8, 6)
	_rd.compute_list_end()
	_rd.free_rid(uset)
	_rd.free_rid(pipeline)
	_rd.free_rid(shader)
	return tex


func _render_callback(_type: int, render_data: RenderData) -> void:
	if not _pipeline.is_valid():
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := render_data.get_render_scene_data() as RenderSceneDataRD
	if buffers == null or scene == null:
		return
	var size := buffers.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	_frame += 1
	if _shaft_size != size:
		if _shaft_tex.is_valid():
			_rd.free_rid(_shaft_tex)
		var fmt := RDTextureFormat.new()
		fmt.width = size.x
		fmt.height = size.y
		fmt.format = RenderingDevice.DATA_FORMAT_R16_SFLOAT
		fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		_shaft_tex = _rd.texture_create(fmt, RDTextureView.new())
		_shaft_size = size
	var div := clampi(cloud_div, 1, 4)
	var csize := Vector2i((size.x + div - 1) / div, (size.y + div - 1) / div)
	if _cloud_size != csize:
		for rid in [_cloud_tex, _cloud_aux, _cloud_hist[0], _cloud_hist[1]]:
			if rid.is_valid():
				_rd.free_rid(rid)
		var cf := RDTextureFormat.new()
		cf.width = csize.x
		cf.height = csize.y
		cf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		cf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		_cloud_tex = _rd.texture_create(cf, RDTextureView.new())
		_cloud_hist[0] = _rd.texture_create(cf, RDTextureView.new())
		_cloud_hist[1] = _rd.texture_create(cf, RDTextureView.new())
		_hist_valid = false
		cf.format = RenderingDevice.DATA_FORMAT_R32G32_SFLOAT
		_cloud_aux = _rd.texture_create(cf, RDTextureView.new())
		_cloud_size = csize
	# Godot's SSAO and the prepass normals exist only while SSAO or SSIL is on.
	var ssao := buffers.get_texture(&"rb_ssao", &"final") if buffers.has_texture(&"rb_ssao", &"final") else RID()
	var normals := buffers.get_texture(&"forward_clustered", &"normal_roughness") \
		if buffers.has_texture(&"forward_clustered", &"normal_roughness") else RID()
	var ao := ao_strength if ssao.is_valid() and normals.is_valid() else 0.0
	var contact := contact_steps if normals.is_valid() else 0
	var lut := _sampler(13, _clamp, _lut)
	if measure:
		_rd.capture_timestamp("atmo_begin")
	for view in buffers.get_view_count():
		var proj := scene.get_view_projection(view)
		var bytes := _params(proj, scene.get_cam_transform(), size, div, csize, ao, contact)
		_rd.buffer_update(_ubo, 0, bytes.size(), bytes)
		var depth := _sampler(1, _nearest, buffers.get_depth_layer(view))
		var ubo := RDUniform.new()
		ubo.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		ubo.binding = 2
		ubo.add_id(_ubo)
		var shape := _sampler(3, _linear, _shape)
		# The transmittance table (tiny: 128 x 64).
		if view == 0:
			var tset := UniformSetCacheRD.get_cache(_lut_shader, 0, [ubo, _image(13, _lut)])
			var tl := _rd.compute_list_begin()
			_rd.compute_list_bind_compute_pipeline(tl, _lut_pipeline)
			_rd.compute_list_bind_uniform_set(tl, tset, 0)
			_rd.compute_list_dispatch(tl, 16, 8, 1)
			_rd.compute_list_end()
		# The clouds, at 1/div resolution.
		var cset := UniformSetCacheRD.get_cache(_cloud_shader, 0, [depth, ubo, shape, _sampler(4, _linear, _detail),
			_sampler(5, _linear, _weather), _image(7, _cloud_tex), _image(8, _cloud_aux), lut])
		var cl := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _cloud_pipeline)
		_rd.compute_list_bind_uniform_set(cl, cset, 0)
		_rd.compute_list_dispatch(cl, (csize.x + 7) / 8, (csize.y + 7) / 8, 1)
		_rd.compute_list_end()
		if measure:
			_rd.capture_timestamp("atmo_clouds")
		# The march against its history (view 0 only: VR would need one history per eye).
		var resolved := _cloud_tex
		if view == 0:
			resolved = _cloud_hist[_hist_i]
			var rset := UniformSetCacheRD.get_cache(_resolve_shader, 0, [ubo, _image(7, _cloud_tex), _image(8, _cloud_aux),
				_sampler(14, _clamp, _cloud_hist[1 - _hist_i]), _image(15, resolved)])
			cl = _rd.compute_list_begin()
			_rd.compute_list_bind_compute_pipeline(cl, _resolve_pipeline)
			_rd.compute_list_bind_uniform_set(cl, rset, 0)
			_rd.compute_list_dispatch(cl, (csize.x + 7) / 8, (csize.y + 7) / 8, 1)
			_rd.compute_list_end()
			_hist_i = 1 - _hist_i
			_hist_valid = true
			_prev_view_proj = proj * Projection(scene.get_cam_transform().affine_inverse())
			if measure:
				_rd.capture_timestamp("atmo_cloud_resolve")
		# The composite, at full resolution.
		var uset := UniformSetCacheRD.get_cache(_shader, 0, [_image(0, buffers.get_color_layer(view)), depth, ubo, shape,
			_image(6, _shaft_tex), _image(9, resolved), _image(10, _cloud_aux),
			_sampler(11, _linear, ssao if ssao.is_valid() else _white),
			_sampler(12, _nearest, normals if normals.is_valid() else _white), lut])
		cl = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _pipeline)
		_rd.compute_list_bind_uniform_set(cl, uset, 0)
		_rd.compute_list_dispatch(cl, (size.x + 7) / 8, (size.y + 7) / 8, 1)
		_rd.compute_list_end()
		if measure:
			_rd.capture_timestamp("atmo_composite")
		_light_shafts(buffers, scene, view, size)
		if measure:
			_rd.capture_timestamp("atmo_shafts")


static func _image(binding: int, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(tex)
	return u


static func _sampler(binding: int, sampler: RID, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(sampler)
	u.add_id(tex)
	return u


func _light_shafts(buffers: RenderSceneBuffersRD, scene: RenderSceneDataRD, view: int, size: Vector2i) -> void:
	if not shafts_enabled or shaft_samples <= 0:
		return
	var cam := scene.get_cam_transform()
	var fwd := -cam.basis.z
	var facing := fwd.dot(sun_direction)
	if facing < 0.05:
		return
	# Where the sun sits on screen (clip space of a far point in its direction).
	var proj := scene.get_view_projection(view)
	var far_point := cam.origin + sun_direction * 5000.0
	var vp := cam.affine_inverse() * far_point
	var clip := proj * Vector4(vp.x, vp.y, vp.z, 1.0)
	if clip.w <= 0.0:
		return
	var ndc := Vector2(clip.x, clip.y) / clip.w
	var sun_uv := ndc * 0.5 + Vector2(0.5, 0.5)
	# Strongest when the sun is low over the camera's horizon and in front of it.
	var up := cam.origin.normalized()
	var low := 1.0 - smoothstep(0.05, 0.6, up.dot(sun_direction))
	var vis := smoothstep(0.05, 0.5, facing) * (1.0 - smoothstep(0.9, 1.6, sun_uv.distance_to(Vector2(0.5, 0.5))))
	# Shafts are light scattered in the air: none from space.
	var alt := cam.origin.length() - planet_radius
	var in_air := 1.0 - smoothstep(atmosphere_height * 0.8, atmosphere_height * 2.2, alt)
	# (M8 world: no sun to shaft under a storm: over its slate sky they read as a white waterfall.)
	var strength := shaft_intensity * vis * (0.35 + 0.65 * low) * in_air * (1.0 - smoothstep(0.1, 0.6, overcast))
	if strength <= 0.01:
		return
	var warm := Color(1.0, 0.95, 0.85).lerp(Color(1.0, 0.62, 0.32), low)
	var push := PackedFloat32Array([sun_uv.x, sun_uv.y, size.x, size.y,
		warm.r * strength, warm.g * strength, warm.b * strength, 0.965,
		float(shaft_samples), 0.9, fmod(_frame * 0.618, 1.0), 0.0]).to_byte_array()
	var color := RDUniform.new()
	color.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	color.binding = 0
	color.add_id(buffers.get_color_layer(view))
	var src := RDUniform.new()
	src.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	src.binding = 1
	src.add_id(_linear)
	src.add_id(_shaft_tex)
	var uset := UniformSetCacheRD.get_cache(_shaft_shader, 0, [color, src])
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _shaft_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, (size.x + 7) / 8, (size.y + 7) / 8, 1)
	_rd.compute_list_end()


func _params(proj: Projection, cam: Transform3D, size: Vector2i, div := 1, csize := Vector2i.ONE, ao := 0.0,
		contact := 0) -> PackedByteArray:
	# The scene data's projection is already the renderer's (flipped Y, reversed Z in [0, 1]).
	var inv := proj.inverse()
	var f := PackedFloat32Array()
	for c in [inv.x, inv.y, inv.z, inv.w]:
		f.append_array([c.x, c.y, c.z, c.w])
	var b := cam.basis
	f.append_array([b.x.x, b.x.y, b.x.z, 0.0, b.y.x, b.y.y, b.y.z, 0.0, b.z.x, b.z.y, b.z.z, 0.0,
		cam.origin.x, cam.origin.y, cam.origin.z, 1.0])
	f.append_array([cam.origin.x, cam.origin.y, cam.origin.z, Time.get_ticks_msec() / 1000.0])
	f.append_array([sun_direction.x, sun_direction.y, sun_direction.z, sun_intensity])
	f.append_array([moon_direction.x, moon_direction.y, moon_direction.z, moon_sky_intensity])
	f.append_array([planet_radius, planet_radius + atmosphere_height, planet_radius + cloud_bottom, planet_radius + cloud_top])
	f.append_array([rayleigh.x, rayleigh.y, rayleigh.z, rayleigh_height])
	f.append_array([mie, mie_height, mie_g, 1.1])
	f.append_array([cloud_coverage, cloud_density, cloud_shape_scale, cloud_detail_scale])
	f.append_array([cloud_wind.x, cloud_wind.y, cloud_wind.z, weather_rotation])
	f.append_array([size.x, size.y, _frame, cloud_steps])
	f.append_array([1.0 if clouds_enabled else 0.0, star_veil, debug_view, atmosphere_steps])
	f.append_array([focus_point.x, focus_point.y, focus_point.z, focus_clear])
	var radii := [0.0, 0.0, 0.0, 0.0]
	var all_storms: Array = ([ash_storm] if not ash_storm.is_empty() else []) + storms + natural_storms
	var flashes := [0.0, 0.0, 0.0, 0.0]
	for i in 4:
		if i < all_storms.size():
			var st: Dictionary = all_storms[i]
			var d: Vector3 = st.dir
			f.append_array([d.x, d.y, d.z, st.intensity])
			radii[i] = st.radius
			flashes[i] = float(st.get("flash", 0.0))
		else:
			f.append_array([0.0, 1.0, 0.0, 0.0])
	f.append_array(radii)
	f.append_array(flashes)
	for c in [proj.x, proj.y, proj.z, proj.w]:
		f.append_array([c.x, c.y, c.z, c.w])
	f.append_array([div, cloud_light_steps, cloud_octaves, contact])
	f.append_array([sun_light.x, sun_light.y, sun_light.z, ao])
	f.append_array([csize.x, csize.y, clearing.x, clearing.y])  # M8 sacred
	for c in [_prev_view_proj.x, _prev_view_proj.y, _prev_view_proj.z, _prev_view_proj.w]:
		f.append_array([c.x, c.y, c.z, c.w])
	f.append_array([1.0 if _hist_valid else 0.0, CLOUD_HISTORY_WEIGHT, clearing.z, clearing.w])  # M8 sacred
	f.append_array([beam.x, beam.y, beam.z, beam.w])  # M8 sacred
	f.append_array([beam_top, beam_fade, 0.0, 0.0])
	f.append_array([echo_sphere.x, echo_sphere.y, echo_sphere.z, echo_sphere.w])
	# M8 world's params (the order among other parts' additions doesn't matter, if the shader's Params agree):
	f.append_array([grade_shadow.r, grade_shadow.g, grade_shadow.b, grade_range.x])
	f.append_array([grade_light.r, grade_light.g, grade_light.b, grade_range.y])
	f.append_array([overcast, cloud_press, cloud_bank.x, cloud_bank.y])
	return f.to_byte_array()
