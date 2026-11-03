class_name PlanetData
extends RefCounted
## The state of a world, stored as cubemaps on the GPU so the simulation and the renderers share it:
##   height:  R32F, elevation in meters relative to sea level
##   surface: RGBA8, R = ash cover, G = life, B = moisture, A = ash crystals
## A CPU copy (refreshed with `read_back()`) serves gameplay queries: ground height, placement, the camera.

signal generated
## Emitted after the live simulation's state was read back into the CPU copy. `regions` lists the
## Vector3i(face, rx, ry) tiles (REGIONS x REGIONS per face) whose surface or height changed noticeably.
signal refreshed(regions: Array)

## Gameplay tiles per cube face side (scatter regions, change tracking).
const REGIONS := 4

const FACE_SIZE := 512

var radius := 400.0
var seed := 7.0
var land_bias := 0.04
var mountain_height := 46.0
var ocean_depth := 24.0
var hill_height := 11.0
## Simulated erosion steps at generation (0 = raw noise terrain).
var erosion_iterations := 250

## Wrap the RD textures; assign to shader uniforms of type samplerCube.
var height_texture := TextureCubemapRD.new()
var surface_texture := TextureCubemapRD.new()
## Oasis centers (Vector4: direction xyz, radius in radians) picked at generation time.
var oases: Array[Vector4] = []

var _height_rd: RID
var _surface_rd: RID
var _heights: Array[PackedFloat32Array] = []
var _surface: Array[PackedByteArray] = []
## Live simulation extras (filled by WorldSim's readback): basalt, wetness, heat, lava cover.
var _surface2: Array[PackedByteArray] = []
## M7: the cover state (WorldSim's readback): marsh, roots, fertile, damp.
var _cover: Array[PackedByteArray] = []
## Share of the land that is alive (0..1), refreshed with each readback.
var life_fraction := 0.0


## Frees the world's cubemaps when the last reference goes (a reload for the title builds a new world).
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or not _height_rd.is_valid():
		return
	# A frame later, once the materials sampling them are gone (see WorldSim).
	var tree := Engine.get_main_loop() as SceneTree
	if tree:
		tree.process_frame.connect(_free_later.bind([_height_rd, _surface_rd]), CONNECT_ONE_SHOT)


static func _free_later(rids: Array) -> void:
	RenderingServer.call_on_render_thread(func() -> void:
		var rd := RenderingServer.get_rendering_device()
		for r: RID in rids:
			if r.is_valid():
				rd.free_rid(r))


func generate() -> void:
	RenderingServer.call_on_render_thread(_generate_rt)


func is_ready() -> bool:
	return _heights.size() == 6


## Elevation (meters above sea level) under a direction from the planet center.
func height_at(dir: Vector3) -> float:
	var f := face_st(dir)
	return _bilinear(_heights[int(f.x)], f.y, f.z)


## Surface sample (r = ash, g = life, b = moisture, a = crystals) under a direction.
func surface_at(dir: Vector3) -> Color:
	var f := face_st(dir)
	var n := FACE_SIZE
	var x := clampi(int(f.y * n), 0, n - 1)
	var y := clampi(int(f.z * n), 0, n - 1)
	var i := (y * n + x) * 4
	var s := _surface[int(f.x)]
	return Color(s[i] / 255.0, s[i + 1] / 255.0, s[i + 2] / 255.0, s[i + 3] / 255.0)


## World position of the ground (or the sea surface when `clamp_to_sea`) under a direction.
func surface_point(dir: Vector3, clamp_to_sea := false) -> Vector3:
	var h := height_at(dir)
	if clamp_to_sea:
		h = maxf(h, 0.0)
	return dir.normalized() * (radius + h)


## The REGIONS x REGIONS tile (Vector3i(face, rx, ry)) that contains a direction.
static func region_of(dir: Vector3) -> Vector3i:
	var f := face_st(dir)
	return Vector3i(int(f.x), clampi(int(f.y * REGIONS), 0, REGIONS - 1), clampi(int(f.z * REGIONS), 0, REGIONS - 1))


## Unit direction for texel center (x, y) of a cube face, matching the GPU convention.
static func cube_dir(face: int, s: float, t: float) -> Vector3:
	var a := s * 2.0 - 1.0
	var b := t * 2.0 - 1.0
	match face:
		0: return Vector3(1.0, -b, -a)
		1: return Vector3(-1.0, -b, a)
		2: return Vector3(a, 1.0, b)
		3: return Vector3(a, -1.0, -b)
		4: return Vector3(a, -b, 1.0)
		_: return Vector3(-a, -b, -1.0)


## Face index and (s, t) in [0, 1] for a direction (Vector3(face, s, t)).
static func face_st(dir: Vector3) -> Vector3:
	var ax := absf(dir.x)
	var ay := absf(dir.y)
	var az := absf(dir.z)
	var face: int
	var sc: float
	var tc: float
	var ma: float
	if ax >= ay and ax >= az:
		ma = ax
		if dir.x > 0.0:
			face = 0; sc = -dir.z; tc = -dir.y
		else:
			face = 1; sc = dir.z; tc = -dir.y
	elif ay >= az:
		ma = ay
		if dir.y > 0.0:
			face = 2; sc = dir.x; tc = dir.z
		else:
			face = 3; sc = dir.x; tc = -dir.z
	else:
		ma = az
		if dir.z > 0.0:
			face = 4; sc = dir.x; tc = -dir.y
		else:
			face = 5; sc = -dir.x; tc = -dir.y
	return Vector3(face, 0.5 * (sc / ma + 1.0), 0.5 * (tc / ma + 1.0))


func _bilinear(arr: PackedFloat32Array, s: float, t: float) -> float:
	var n := FACE_SIZE
	var fx := s * n - 0.5
	var fy := t * n - 0.5
	var x0 := clampi(int(floor(fx)), 0, n - 1)
	var y0 := clampi(int(floor(fy)), 0, n - 1)
	var x1 := mini(x0 + 1, n - 1)
	var y1 := mini(y0 + 1, n - 1)
	var tx := clampf(fx - x0, 0.0, 1.0)
	var ty := clampf(fy - y0, 0.0, 1.0)
	var a := lerpf(arr[y0 * n + x0], arr[y0 * n + x1], tx)
	var b := lerpf(arr[y1 * n + x0], arr[y1 * n + x1], tx)
	return lerpf(a, b, ty)


## M7: the cover state at a direction: r = marsh (reeds, pools), g = roots (bound soil, root bridges),
## b = fertile (burn scars; reserved for a later Renewal burn), a = damp (soil moisture as a 0..1 wet look).
## Zeros before the live simulation's first readback.
func cover_at(dir: Vector3) -> Color:
	if _cover.size() != 6:
		return Color(0, 0, 0, 0)
	var f := face_st(dir)
	var n := FACE_SIZE
	var i := (clampi(int(f.z * n), 0, n - 1) * n + clampi(int(f.y * n), 0, n - 1)) * 4
	var s := _cover[int(f.x)]
	return Color(s[i] / 255.0, s[i + 1] / 255.0, s[i + 2] / 255.0, s[i + 3] / 255.0)


## Raw cover bytes of a face (RGBA8, FACE_SIZE^2), or empty before the live sim's first readback.
func cover_bytes(face: int) -> PackedByteArray:
	return _cover[face] if _cover.size() == 6 else PackedByteArray()


## Live-simulation sample (r = basalt, g = wetness, b = heat, a = lava cover); zeros before the sim runs.
func surface2_at(dir: Vector3) -> Color:
	if _surface2.size() != 6:
		return Color(0, 0, 0, 0)
	var f := face_st(dir)
	var n := FACE_SIZE
	var i := (clampi(int(f.z * n), 0, n - 1) * n + clampi(int(f.y * n), 0, n - 1)) * 4
	var s := _surface2[int(f.x)]
	return Color(s[i] / 255.0, s[i + 1] / 255.0, s[i + 2] / 255.0, s[i + 3] / 255.0)


## Raw surface2 bytes of a face (RGBA8, FACE_SIZE^2), or empty before the live sim's first readback.
func surface2_bytes(face: int) -> PackedByteArray:
	return _surface2[face] if _surface2.size() == 6 else PackedByteArray()


func height_rid() -> RID:
	return _height_rd


func surface_rid() -> RID:
	return _surface_rd


## Replaces the CPU copy with a fresh readback from the live simulation (main thread).
func apply_readback(heights: Array, surface: Array, surface2: Array) -> void:
	commit_readback(heights, surface, surface2, life_of(heights, surface))


## Swaps in a readback whose life fraction is already known (WorldSim works it out on a worker thread):
## only references change hands here, nothing is copied. `cover` (M7) is kept when not given.
func commit_readback(heights: Array, surface: Array, surface2: Array, life: float, cover: Array = []) -> void:
	for f in 6:
		_heights[f] = heights[f]
		_surface[f] = surface[f]
	_surface2.clear()
	if surface2.size() == 6:
		for f in 6:
			_surface2.append(surface2[f])
	if cover.size() == 6:
		_cover.clear()
		for f in 6:
			_cover.append(cover[f])
	life_fraction = life


## Share of the land that is alive, on a coarse grid (pure: safe on any thread).
static func life_of(heights: Array, surface: Array) -> float:
	var alive := 0
	var land := 0
	var n := FACE_SIZE
	for f in 6:
		var hs: PackedFloat32Array = heights[f]
		var su: PackedByteArray = surface[f]
		for y in range(4, n, 16):
			for x in range(4, n, 16):
				var i := y * n + x
				if hs[i] > 0.5:
					land += 1
					alive += su[i * 4 + 1]
	return alive / 255.0 / maxf(land, 1)


## A saved world (SaveGame): the CPU copy and the GPU textures from saved bytes (height as float32 bytes,
## surface and surface2 as RGBA8), before the simulation starts.
func restore(height_bytes: Array, surface: Array, surface2: Array) -> void:
	var heights: Array = []
	for b in height_bytes:
		heights.append((b as PackedByteArray).to_float32_array())
	commit_readback(heights, surface, surface2, life_of(heights, surface))
	RenderingServer.call_on_render_thread(func() -> void:
		var rd := RenderingServer.get_rendering_device()
		for face in 6:
			rd.texture_update(_height_rd, face, height_bytes[face])
			rd.texture_update(_surface_rd, face, surface[face]))


# --- GPU side (render thread) -------------------------------------------------------------------

func _generate_rt() -> void:
	var rd := RenderingServer.get_rendering_device()
	_height_rd = _make_cube(rd, RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	_surface_rd = _make_cube(rd, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	if _load_cache(rd):
		_finish.call_deferred()
		return

	var groups := FACE_SIZE / 8
	var height_shader := _load_shader(rd, "res://shaders/compute/planet_height.glsl")
	var params := PackedFloat32Array([FACE_SIZE, seed, land_bias, mountain_height, ocean_depth, hill_height, 0, 0])
	_dispatch(rd, height_shader, [_image_uniform(0, _height_rd)], params.to_byte_array(), Vector3i(groups, groups, 6))

	var sim := PlanetSim.new()
	sim.setup(rd, _height_rd, FACE_SIZE, radius)
	var t0 := Time.get_ticks_msec()
	sim.run(erosion_iterations)
	if erosion_iterations > 0:
		rd.texture_get_data(_height_rd, 0)  # wait for the GPU, for the timing below
		print("erosion: %d steps in %d ms" % [erosion_iterations, Time.get_ticks_msec() - t0])
		_fill_pits(rd)

	_heights.clear()
	for face in 6:
		_heights.append(rd.texture_get_data(_height_rd, face).to_float32_array())

	oases = _pick_oases()
	var buf := PackedFloat32Array()
	for o in oases:
		buf.append_array([o.x, o.y, o.z, o.w])
	var oasis_buffer := rd.storage_buffer_create(buf.size() * 4, buf.to_byte_array())
	var surface_shader := _load_shader(rd, "res://shaders/compute/planet_surface.glsl")
	var sb := RDUniform.new()
	sb.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	sb.binding = 2
	sb.add_id(oasis_buffer)
	params = PackedFloat32Array([FACE_SIZE, seed, oases.size(), 0])
	_dispatch(rd, surface_shader, [_image_uniform(0, _height_rd), _image_uniform(1, _surface_rd), sb,
		_image_uniform(3, sim.flow)], params.to_byte_array(), Vector3i(groups, groups, 6))

	_surface.clear()
	for face in 6:
		_surface.append(rd.texture_get_data(_surface_rd, face))
	sim.free_all()
	rd.free_rid(oasis_buffer)
	rd.free_rid(height_shader)
	rd.free_rid(surface_shader)
	_save_cache()
	_finish.call_deferred()


## M7: fills the small closed pits the pre-erosion digs (shaders/compute/pit_fill.glsl): rings of 1 to 8 texels,
## then 32 sink passes (pits up to a few dozen texels fill to their spill point; larger basins keep their lakes).
func _fill_pits(rd: RenderingDevice) -> void:
	var tmp := _make_cube(rd, RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	var shader := _load_shader(rd, "res://shaders/compute/pit_fill.glsl")
	var groups := FACE_SIZE / 8
	var rings: Array = [1.0, 2.0, 3.0, 4.0, 6.0, 8.0, 3.0]
	for i in 16:
		rings.append(0.0)  # sink passes (pit_fill.glsl)
	for ring: float in rings:
		for pair in [[_height_rd, tmp], [tmp, _height_rd]]:
			var params := PackedFloat32Array([FACE_SIZE, ring, 6.0, 0.0])
			_dispatch(rd, shader, [_image_uniform(0, pair[0]), _image_uniform(1, pair[1])], params.to_byte_array(),
				Vector3i(groups, groups, 6))
	rd.free_rid(shader)
	rd.free_rid(tmp)


# --- Cache: generation (with erosion) is slow on software GPUs, so keep the result per parameters ---

const CACHE_DIR := "user://world_cache/"
## The generator's shaders: the cache key hashes their contents (M7: not their modification times, which
## change with every checkout and with edits to the live simulation).
const GEN_FILES: Array[String] = ["res://shaders/compute/planet_height.glsl", "res://shaders/compute/planet_surface.glsl",
	"res://shaders/compute/common.glslinc", "res://shaders/compute/pit_fill.glsl"]
## Bump when what generation does changes outside GEN_FILES: the pre-erosion (erosion.glsl, PlanetSim's
## defaults) or the oases. Live-only simulation changes (M7: soil water, cover) leave generated worlds alone.
const GEN_VERSION := 3  # 2: M7 pit fill after the pre-erosion; 3: and sink passes


func _cache_path() -> String:
	var key: Array = [FACE_SIZE, radius, seed, land_bias, mountain_height, ocean_depth, hill_height, erosion_iterations,
		GEN_VERSION]
	for f in GEN_FILES:
		key.append(FileAccess.get_md5(f))
	return CACHE_DIR + "world_%x.bin" % hash(key)


func _save_cache() -> void:
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var f := FileAccess.open_compressed(_cache_path(), FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	f.store_var(oases)
	for face in 6:
		f.store_var(_heights[face])
		f.store_var(_surface[face])


func _load_cache(rd: RenderingDevice) -> bool:
	if OS.get_cmdline_user_args().has("--regen"):
		return false
	var path := _cache_path()
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	var o: Variant = f.get_var()
	oases.clear()
	for v in o:
		oases.append(v)
	_heights.clear()
	_surface.clear()
	for face in 6:
		var hgt: PackedFloat32Array = f.get_var()
		var srf: PackedByteArray = f.get_var()
		_heights.append(hgt)
		_surface.append(srf)
		rd.texture_update(_height_rd, face, hgt.to_byte_array())
		rd.texture_update(_surface_rd, face, srf)
	return true


func _finish() -> void:
	height_texture.texture_rd_rid = _height_rd
	surface_texture.texture_rd_rid = _surface_rd
	generated.emit()


func _make_cube(rd: RenderingDevice, format: int) -> RID:
	var fmt := RDTextureFormat.new()
	fmt.width = FACE_SIZE
	fmt.height = FACE_SIZE
	fmt.array_layers = 6
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_CUBE
	fmt.format = format
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	return rd.texture_create(fmt, RDTextureView.new())


static func _load_shader(rd: RenderingDevice, path: String) -> RID:
	var file: RDShaderFile = load(path)
	var spirv := file.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("%s: %s" % [path, spirv.compile_error_compute])
	return rd.shader_create_from_spirv(spirv, path.get_file())


static func _image_uniform(binding: int, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(tex)
	return u


static func _dispatch(rd: RenderingDevice, shader: RID, uniforms: Array, push: PackedByteArray, groups: Vector3i) -> void:
	var pipeline := rd.compute_pipeline_create(shader)
	var uset := rd.uniform_set_create(uniforms, shader, 0)
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipeline)
	rd.compute_list_bind_uniform_set(cl, uset, 0)
	rd.compute_list_set_push_constant(cl, push, push.size())
	rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	rd.compute_list_end()
	rd.free_rid(uset)
	rd.free_rid(pipeline)


## Oases sit on low, gentle land near the sea, far apart from each other.
func _pick_oases() -> Array[Vector4]:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed * 1000.0) + 17
	var candidates: Array = []
	for i in 3000:
		var d := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		var h := height_at(d)
		if h < 2.0 or h > 16.0:
			continue
		var t := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
		var b := d.cross(t)
		var e := 0.03
		var rough := 0.0
		for k in 4:
			var off := (t * cos(k * PI * 0.5) + b * sin(k * PI * 0.5)) * e
			rough += absf(height_at((d + off).normalized()) - h)
		# Prefer flat ground a little above the sea.
		candidates.append([rough + absf(h - 6.0) * 0.4, d])
	candidates.sort_custom(func(a, b): return a[0] < b[0])
	var picked: Array[Vector4] = []
	var radii := [0.24, 0.13, 0.09]
	for c in candidates:
		var d: Vector3 = c[1]
		var ok := true
		for p in picked:
			if Vector3(p.x, p.y, p.z).angle_to(d) < 0.9:
				ok = false
				break
		if ok:
			picked.append(Vector4(d.x, d.y, d.z, radii[picked.size()]))
			if picked.size() == radii.size():
				break
	return picked


# --- Test helpers (living vegetation, src/dev/growth_test.gd) ------------------------------------
# These edit the CPU copy only: the live simulation never sees them. debug_upload_surface() pushes the
# CPU surface to the GPU so the terrain shows an edit in screenshots.

## Moves surface `channel` (0 = ash, 1 = life, 2 = moisture, 3 = crystals) toward `value` within
## `radius_m` meters of `dir`, with a soft edge (full strength inside 60 % of the radius). Stays on the
## cube face that contains `dir`. Returns the touched regions (Vector3i(face, rx, ry)).
func debug_set_surface(dir: Vector3, radius_m: float, channel: int, value: float) -> Array:
	var f := face_st(dir)
	var face := int(f.x)
	var n := FACE_SIZE
	var reach := int(ceil(radius_m / (PI * 0.5 * radius / n))) + 2
	var cx := int(f.y * n)
	var cy := int(f.z * n)
	var center := dir.normalized()
	var target := clampi(int(round(value * 255.0)), 0, 255)
	var touched := {}
	var s := _surface[face]
	for y in range(maxi(cy - reach, 0), mini(cy + reach + 1, n)):
		for x in range(maxi(cx - reach, 0), mini(cx + reach + 1, n)):
			var d := cube_dir(face, (x + 0.5) / n, (y + 0.5) / n).normalized()
			var dist := center.angle_to(d) * radius
			if dist >= radius_m:
				continue
			var k := 1.0 - smoothstep(radius_m * 0.6, radius_m, dist)
			var i := (y * n + x) * 4 + channel
			s[i] = int(round(lerpf(s[i], target, k)))
			touched[region_of(d)] = true
	_surface[face] = s
	return touched.keys()


## Uploads the CPU surface copy to the GPU texture (render thread).
func debug_upload_surface() -> void:
	RenderingServer.call_on_render_thread(func() -> void:
		var rd := RenderingServer.get_rendering_device()
		for face in 6:
			rd.texture_update(_surface_rd, face, _surface[face]))
