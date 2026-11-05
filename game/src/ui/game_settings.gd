class_name GameSettings
extends RefCounted
## Player settings, stored in user://settings.cfg and applied at startup and whenever they change.
## The settings screen (src/ui/menus/settings_panel.gd) edits them. Other systems read them directly:
##   subtitles, text_chars_per_second()   dialogue and the HUD's speech box
##   time_speed                            the day's speed when play begins (Main)
##   quality (0..3), preset()              the quality preset; other systems scale their own cost with it
##                                         (M7: foliage density, water detail, texture sizes)
##   fit_render_scale(viewport)            the 3D render scale and anti-aliasing (Main, every half second)
##   register_environment(env)             Main's Environment: SSAO, SSIL and volumetric fog follow the preset
##   cloud_steps(), cloud_settings()       the cloud raymarch (Main and TimeOfDay, every frame)
##   sim_max_steps()                       simulation steps allowed per frame (for WorldSim, see below)
##   edge_pan                              the camera moves when the cursor touches the window's edge
##
## M7 light: the reference is now a mid to high-end gaming PC. High holds 1440p at 60+ on an RTX 3070,
## RTX 4060 Ti or RX 7700 class card; Ultra is for an RX 7900 XT class card. The default preset is High on
## Windows and Linux and Medium on macOS (the Mac stays, scaled down).
##
## Anti-aliasing and render scale (decided in M7):
## - PCs render the 3D view at native resolution ("Automatic" = 100%). M6 fitted it to ~1440p with FSR 1,
##   which blurred everything on a Retina Mac; only macOS keeps a fit, to a pixel budget per preset.
## - High and Ultra resolve with FSR 2 at scale 1.0 ("native AA"): temporal, the steadiest on thin foliage,
##   with light RCAS sharpening (fsr_sharpness). Medium uses Godot's TAA (cheaper, a little softer). Low uses
##   SMAA (no temporal smear, some shimmer on foliage).
## - No MSAA: with dense alpha-tested foliage it is costly in Forward+, FSR 2 doesn't take it, and the
##   atmosphere pass reads the single-sample depth. Foliage stability comes from the temporal resolve.
## Indirect light (decided in M7): SSIL (High: low, Ultra: medium), not SDFGI. SDFGI voxelizes the meshes
## once per cascade move and treats them as static, but the land here is the terrain shader displacing a
## flat chunk from the height cubemap, which spells change every second (uplift, lava, erosion): its GI
## would lag the world. Its sky term would be black space (the sky light is emission, planet_light), and
## the camera's jumps from the ground to orbit re-voxelize every cascade (a hitch). SSIL bounces the lit
## frame, so it follows every change, and the sky light (emission) bounces with it.
## - A render scale below 100% upscales with FSR 2 (Medium and up) or FSR 1 (Low). On macOS with Metal,
##   MetalFX temporal upscaling replaces FSR 2 and the native-scale presets use TAA.

const PATH := "user://settings.cfg"
## Settings files older than this get the M7 defaults for the video settings (quality, render scale).
const VIDEO_VERSION := 7
## RCAS strength for FSR 2 at native scale. Measured with the wind frozen on an RX 9070 XT (share of pixels still
## changing on a still camera): no AA 2.1%, TAA 0.04%, FSR 2 at 0.3 6.5%, at 1.0 4.3%, at 2.0 2.8%. Sharpening makes
## FSR 2's own jitter crawl; 1.0 keeps nearly all the crispness of 0.3 in side-by-side crops.
const SHARP_NATIVE := 1.0

const QUALITY_NAMES: Array[String] = ["Low", "Medium", "High", "Ultra"]
## Anti-aliasing (Settings, Display): Automatic follows the preset (see the notes above). FSR 2 is the sharper,
## TAA the steadier and cheaper, but it smears what moves. Only the player can judge that in motion.
const AA_NAMES: Array[String] = ["Automatic", "FSR 2", "TAA"]
const CLOUD_NAMES: Array[String] = ["Low", "Medium", "High", "Ultra"]
const RENDER_SCALE_STEPS: Array[float] = [0.0, 0.5, 0.67, 0.75, 0.85, 1.0]  ## 0 = automatic
const TIME_SPEEDS: Array[float] = [0.5, 1.0, 2.0, 4.0]
const TIME_SPEED_NAMES: Array[String] = ["Slow", "Natural", "Brisk", "Swift"]
const TEXT_SPEED_NAMES: Array[String] = ["Slow", "Normal", "Fast", "Instant"]
## The narrative part's voices play on this bus; it is created at startup if the layout lacks it.
const VOICE_BUS := &"Voices"

## The quality presets (M7 light). Shadows: atlas size, PCF filter, cascades, distance (times the camera's
## altitude-based distance in TimeOfDay) and the sun's angular size (> 0 = PCSS penumbrae). ssao / ssil:
## Godot's quality enum, -1 = off. contact: screen-space contact shadow steps (atmosphere pass, 0 = off).
## fog: valley mist (Godot volumetric fog; fog_size = froxel width and depth). shafts: light-shaft samples.
## atmo_steps: scattering steps per pixel. sim_steps: simulation steps per frame at most. mac_pixels: the
## macOS "Automatic" render budget (pixels; 0 = native).
const PRESETS: Array[Dictionary] = [
	{  # Low
		shadow_atlas = 2048, shadow_filter = RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, shadow_splits = 2,
		shadow_distance = 0.6, sun_size = 0.0,
		ssao = -1, ssil = -1, contact = 0, fog = false, fog_size = Vector2i(32, 32), fog_filter = false,
		shafts = 0, atmo_steps = 8, sim_steps = 2,
		aniso = Viewport.ANISOTROPY_4X, lod = 1.6, mac_pixels = 1.6e6,
	},
	{  # Medium
		shadow_atlas = 4096, shadow_filter = RenderingServer.SHADOW_QUALITY_SOFT_LOW, shadow_splits = 4,
		shadow_distance = 0.8, sun_size = 0.0,
		ssao = RenderingServer.ENV_SSAO_QUALITY_LOW, ssil = -1, contact = 0,
		fog = true, fog_size = Vector2i(48, 48), fog_filter = false,
		shafts = 24, atmo_steps = 10, sim_steps = 3,
		aniso = Viewport.ANISOTROPY_8X, lod = 1.2, mac_pixels = 2.6e6,
	},
	{  # High
		shadow_atlas = 4096, shadow_filter = RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, shadow_splits = 4,
		shadow_distance = 1.0, sun_size = 0.5,
		ssao = RenderingServer.ENV_SSAO_QUALITY_MEDIUM, ssil = RenderingServer.ENV_SSIL_QUALITY_LOW, contact = 10,
		fog = true, fog_size = Vector2i(64, 64), fog_filter = true,
		shafts = 40, atmo_steps = 14, sim_steps = 4,
		aniso = Viewport.ANISOTROPY_16X, lod = 1.0, mac_pixels = 3.7e6,
	},
	{  # Ultra
		shadow_atlas = 8192, shadow_filter = RenderingServer.SHADOW_QUALITY_SOFT_HIGH, shadow_splits = 4,
		shadow_distance = 1.3, sun_size = 0.6,
		ssao = RenderingServer.ENV_SSAO_QUALITY_HIGH, ssil = RenderingServer.ENV_SSIL_QUALITY_MEDIUM, contact = 16,
		fog = true, fog_size = Vector2i(96, 80), fog_filter = true,
		shafts = 64, atmo_steps = 16, sim_steps = 4,
		aniso = Viewport.ANISOTROPY_16X, lod = 0.75, mac_pixels = 0.0,
	},
]
## Cloud detail (its own setting; a preset sets it to the same level): raymarch steps at most, light steps
## toward the sun, the resolution divisor of the cloud pass (2 = half resolution, depth-aware upsampling),
## and multi-scattering octaves (brighter, softer cloud interiors).
const CLOUDS: Array[Dictionary] = [
	{steps = 40, light_steps = 3, div = 4, octaves = 1},
	{steps = 64, light_steps = 4, div = 2, octaves = 1},
	{steps = 96, light_steps = 5, div = 2, octaves = 2},
	{steps = 144, light_steps = 6, div = 2, octaves = 3},
]

# Display
static var fullscreen := false
static var vsync := true
static var quality := default_quality()  ## 0 low, 1 medium, 2 high, 3 ultra (see PRESETS)
static var render_scale := 0.0  ## 0 = automatic (native on PCs, a pixel budget on macOS), else the fraction
static var aa_mode := 0  ## AA_NAMES: 0 automatic, 1 FSR 2, 2 TAA
static var cloud_quality := default_quality()  ## 0..3, CLOUDS; follows `quality` (F2 cycles it in play)
# Audio, 0..1
static var master := 1.0
static var music := 0.8
static var ambience := 0.9
static var effects := 0.9
static var voices := 1.0
# Game
static var time_speed := 1.0   ## multiplier of the natural day
static var subtitles := true
static var text_speed := 1     ## index into TEXT_SPEED_NAMES
# Controls
static var edge_pan := false   ## PlanetCamera: the cursor at the window's edge moves the view

static var _loaded := false
static var _applied_quality := -1
static var _env: Environment


## High on Windows and Linux, Medium on macOS.
static func default_quality() -> int:
	return 1 if OS.get_name() == "macOS" else 2


static func load_settings() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		fullscreen = cfg.get_value("video", "fullscreen", fullscreen)
		vsync = cfg.get_value("video", "vsync", vsync)
		if int(cfg.get_value("video", "version", 0)) >= VIDEO_VERSION:
			quality = clampi(cfg.get_value("video", "quality", quality), 0, 3)
			render_scale = cfg.get_value("video", "render_scale", render_scale)
			aa_mode = clampi(cfg.get_value("video", "aa_mode", aa_mode), 0, 2)
			cloud_quality = clampi(cfg.get_value("video", "cloud_quality", cloud_quality), 0, 3)
		master = cfg.get_value("audio", "master", master)
		music = cfg.get_value("audio", "music", music)
		ambience = cfg.get_value("audio", "ambience", ambience)
		effects = cfg.get_value("audio", "effects", effects)
		voices = cfg.get_value("audio", "voices", voices)
		time_speed = cfg.get_value("game", "time_speed", time_speed)
		subtitles = cfg.get_value("game", "subtitles", subtitles)
		text_speed = clampi(cfg.get_value("game", "text_speed", text_speed), 0, 3)
		edge_pan = cfg.get_value("controls", "edge_pan", edge_pan)
	# Dev: --quality=0..3 picks a preset for this run (screenshots, perf runs); not saved.
	if Shot.args.has("quality"):
		set_quality(int(Shot.arg("quality")))


static func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "version", VIDEO_VERSION)
	cfg.set_value("video", "fullscreen", fullscreen)
	cfg.set_value("video", "vsync", vsync)
	cfg.set_value("video", "quality", quality)
	cfg.set_value("video", "render_scale", render_scale)
	cfg.set_value("video", "aa_mode", aa_mode)
	cfg.set_value("video", "cloud_quality", cloud_quality)
	cfg.set_value("audio", "master", master)
	cfg.set_value("audio", "music", music)
	cfg.set_value("audio", "ambience", ambience)
	cfg.set_value("audio", "effects", effects)
	cfg.set_value("audio", "voices", voices)
	cfg.set_value("game", "time_speed", time_speed)
	cfg.set_value("game", "subtitles", subtitles)
	cfg.set_value("game", "text_speed", text_speed)
	cfg.set_value("controls", "edge_pan", edge_pan)
	cfg.save(PATH)


## The current quality preset (a PRESETS entry).
static func preset() -> Dictionary:
	return PRESETS[clampi(quality, 0, 3)]


## The current cloud detail (a CLOUDS entry).
static func cloud_settings() -> Dictionary:
	return CLOUDS[clampi(cloud_quality, 0, 3)]


static func cloud_steps() -> int:
	return cloud_settings().steps


## Simulation steps per frame at most: a slow frame then slows the world a little instead of making the
## next frame slower still. WorldSim caps at 4 itself; it reads this if it gains a `max_steps_per_frame`.
static func sim_max_steps() -> int:
	return preset().sim_steps


## Characters per second for typed-out dialogue; INF shows a line at once.
static func text_chars_per_second() -> float:
	return [24.0, 42.0, 80.0, INF][clampi(text_speed, 0, 3)]


## Picks a quality preset (PRESETS) and the matching cloud detail.
static func set_quality(q: int) -> void:
	quality = clampi(q, 0, 3)
	cloud_quality = quality


## Main's Environment: SSAO, SSIL and the volumetric fog's resolution follow the preset from now on.
static func register_environment(env: Environment) -> void:
	_env = env
	_applied_quality = -1
	_apply_quality()


## The 3D render scale and anti-aliasing for a viewport (see the notes at the top). Cheap: Main calls it
## every half second so "Automatic" follows the window on macOS.
static func fit_render_scale(vp: Viewport) -> void:
	if vp == null:
		return
	var p := preset()
	var scale := render_scale
	if scale <= 0.0:
		scale = 1.0
		if OS.get_name() == "macOS" and p.mac_pixels > 0.0:
			var px := vp.get_visible_rect().size * vp.get_final_transform().get_scale()
			scale = sqrt(p.mac_pixels / maxf(px.x * px.y, 1.0))
	var metal := RenderingServer.get_current_rendering_driver_name() == "metal"
	scale = clampf(scale, 0.5, 1.0)
	if scale > 0.97:
		scale = 1.0
	var mode := Viewport.SCALING_3D_MODE_BILINEAR
	var taa := false
	var smaa := false
	# The player's choice, else the preset's: 0 SMAA (Low), 1 FSR 2 (High and Ultra), 2 TAA (Medium, and Metal).
	var aa := aa_mode if aa_mode > 0 else (0 if quality <= 0 else (1 if quality >= 2 else 2))
	if metal and aa == 1:
		aa = 2
	if aa == 0:
		smaa = true
		if scale < 1.0:
			mode = Viewport.SCALING_3D_MODE_FSR
	elif scale < 1.0:
		mode = Viewport.SCALING_3D_MODE_METALFX_TEMPORAL if metal else Viewport.SCALING_3D_MODE_FSR2
	elif aa == 1:
		mode = Viewport.SCALING_3D_MODE_FSR2  # native AA
	else:
		taa = true
	# TAA softens the textures; a small negative mip bias gets the crispness back (measured: no more flicker).
	var bias := -0.5 if taa else 0.0
	if not is_equal_approx(vp.texture_mipmap_bias, bias):
		vp.texture_mipmap_bias = bias
	if vp.scaling_3d_mode != mode:
		vp.scaling_3d_mode = mode
	if absf(vp.scaling_3d_scale - scale) > 0.005:
		vp.scaling_3d_scale = scale
	if vp.use_taa != taa:
		vp.use_taa = taa
	var ssaa := Viewport.SCREEN_SPACE_AA_SMAA if smaa else Viewport.SCREEN_SPACE_AA_DISABLED
	if vp.screen_space_aa != ssaa:
		vp.screen_space_aa = ssaa
	# RCAS: 0 is the sharpest, each whole step halves it. Godot's default when upscaling; lighter at native (SHARP_NATIVE).
	var sharp := SHARP_NATIVE if scale >= 1.0 else 0.2
	if not is_equal_approx(vp.fsr_sharpness, sharp):
		vp.fsr_sharpness = sharp
	if vp.anisotropic_filtering_level != p.aniso:
		vp.anisotropic_filtering_level = p.aniso
	if not is_equal_approx(vp.mesh_lod_threshold, p.lod):
		vp.mesh_lod_threshold = p.lod


## Applies window, rendering and audio settings (cloud detail is read by Main each frame).
static func apply() -> void:
	if not Shot.active():
		var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != mode:
			DisplayServer.window_set_mode(mode)
		var vs := DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED
		if DisplayServer.window_get_vsync_mode() != vs:
			DisplayServer.window_set_vsync_mode(vs)
	_apply_quality()
	_ensure_bus(VOICE_BUS)
	_bus_volume(&"Master", master)
	_bus_volume(&"Music", music)
	_bus_volume(&"Ambience", ambience)
	_bus_volume(&"SFX", effects)
	_bus_volume(VOICE_BUS, voices)


## The viewport that shows the 3D world: the window, or the screenshot viewport while shooting.
static func _view_viewport() -> Viewport:
	if Shot.active():
		return Shot.ui_parent() as Viewport
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root if tree else null


## The shadow atlas and the global effect qualities only change with the preset (a new atlas is a
## reallocation); the viewport and the Environment are set every time.
static func _apply_quality() -> void:
	var q := clampi(quality, 0, 3)
	var p := preset()
	fit_render_scale(_view_viewport())
	if _env:
		_env.ssao_enabled = p.ssao >= 0
		_env.ssil_enabled = p.ssil >= 0
	if q == _applied_quality:
		return
	_applied_quality = q
	RenderingServer.directional_shadow_atlas_set_size(p.shadow_atlas, true)
	RenderingServer.directional_soft_shadow_filter_set_quality(p.shadow_filter)
	RenderingServer.positional_soft_shadow_filter_set_quality(p.shadow_filter)
	if p.ssao >= 0:
		# Half size below Ultra; fades out between 60 and 320 m from the camera.
		RenderingServer.environment_set_ssao_quality(p.ssao, q < 3, 0.5, 2, 60.0, 320.0)
	if p.ssil >= 0:
		RenderingServer.environment_set_ssil_quality(p.ssil, true, 0.5, 4, 50.0, 300.0)
	RenderingServer.environment_set_volumetric_fog_volume_size(p.fog_size.x, p.fog_size.y)
	RenderingServer.environment_set_volumetric_fog_filter_active(p.fog_filter)


static func _ensure_bus(bus: StringName) -> void:
	if AudioServer.get_bus_index(bus) >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, bus)
	AudioServer.set_bus_send(i, &"Master")


static func _bus_volume(bus: StringName, v: float) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i >= 0:
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)))
		AudioServer.set_bus_mute(i, v <= 0.001)
