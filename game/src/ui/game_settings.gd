class_name GameSettings
extends RefCounted
## Player settings, stored in user://settings.cfg and applied at startup and whenever they change.
## The settings screen (src/ui/menus/settings_panel.gd) edits them. Other systems read them directly:
##   subtitles, text_chars_per_second()   dialogue and the HUD's speech box
##   time_speed                            the day's speed when play begins (Main)
##   fit_render_scale(viewport)            the 3D render scale (Main, every half second)
##   cloud_steps()                         the cloud raymarch (Main, every frame)
##   edge_pan                              the camera moves when the cursor touches the window's edge

const PATH := "user://settings.cfg"

const QUALITY_NAMES: Array[String] = ["Low", "Medium", "High", "Ultra"]
const RENDER_SCALE_STEPS: Array[float] = [0.0, 0.5, 0.67, 0.75, 0.85, 1.0]  ## 0 = automatic
const TIME_SPEEDS: Array[float] = [0.5, 1.0, 2.0, 4.0]
const TIME_SPEED_NAMES: Array[String] = ["Slow", "Natural", "Brisk", "Swift"]
const TEXT_SPEED_NAMES: Array[String] = ["Slow", "Normal", "Fast", "Instant"]
## The narrative part's voices play on this bus; it is created at startup if the layout lacks it.
const VOICE_BUS := &"Voices"

# Display
static var fullscreen := false
static var vsync := true
static var quality := 2        ## 0 low, 1 medium, 2 high (the project's own settings), 3 ultra
static var render_scale := 0.0  ## 0 = automatic (about 1440p on big windows), else the fraction
static var cloud_quality := 1  ## 0 low, 1 medium, 2 high; follows `quality` (F2 cycles it in play)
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


static func load_settings() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	fullscreen = cfg.get_value("video", "fullscreen", fullscreen)
	vsync = cfg.get_value("video", "vsync", vsync)
	quality = clampi(cfg.get_value("video", "quality", quality), 0, 3)
	render_scale = cfg.get_value("video", "render_scale", render_scale)
	cloud_quality = clampi(cfg.get_value("video", "cloud_quality", cloud_quality), 0, 2)
	master = cfg.get_value("audio", "master", master)
	music = cfg.get_value("audio", "music", music)
	ambience = cfg.get_value("audio", "ambience", ambience)
	effects = cfg.get_value("audio", "effects", effects)
	voices = cfg.get_value("audio", "voices", voices)
	time_speed = cfg.get_value("game", "time_speed", time_speed)
	subtitles = cfg.get_value("game", "subtitles", subtitles)
	text_speed = clampi(cfg.get_value("game", "text_speed", text_speed), 0, 3)
	edge_pan = cfg.get_value("controls", "edge_pan", edge_pan)


static func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "fullscreen", fullscreen)
	cfg.set_value("video", "vsync", vsync)
	cfg.set_value("video", "quality", quality)
	cfg.set_value("video", "render_scale", render_scale)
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


static func cloud_steps() -> int:
	return [48, 96, 160][clampi(cloud_quality, 0, 2)]


## Characters per second for typed-out dialogue; INF shows a line at once.
static func text_chars_per_second() -> float:
	return [24.0, 42.0, 80.0, INF][clampi(text_speed, 0, 3)]


## Picks a quality preset: shadows, soft-shadow filtering, ambient occlusion and cloud detail.
static func set_quality(q: int) -> void:
	quality = clampi(q, 0, 3)
	cloud_quality = [0, 1, 1, 2][quality]


## Keeps the 3D render near 1440p on big (Retina) windows unless the player chose a fixed scale; the UI
## stays sharp at full resolution either way.
static func fit_render_scale(vp: Viewport) -> void:
	var scale := render_scale
	if scale <= 0.0:
		var w := float(vp.get_visible_rect().size.x) * float(vp.get_final_transform().get_scale().x)
		scale = clampf(2560.0 / maxf(w, 1.0), 0.5, 1.0)
	if absf(vp.scaling_3d_scale - scale) > 0.02:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if scale < 1.0 else Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = scale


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
		var tree := Engine.get_main_loop() as SceneTree
		if tree and render_scale > 0.0:
			fit_render_scale(tree.root)
	_ensure_bus(VOICE_BUS)
	_bus_volume(&"Master", master)
	_bus_volume(&"Music", music)
	_bus_volume(&"Ambience", ambience)
	_bus_volume(&"SFX", effects)
	_bus_volume(VOICE_BUS, voices)


## Rendering quality changes reallocate the shadow atlas, so they only apply when the preset changes.
static func _apply_quality() -> void:
	var q := clampi(quality, 0, 3)
	if q == _applied_quality:
		return
	_applied_quality = q
	RenderingServer.directional_shadow_atlas_set_size([2048, 4096, 8192, 8192][q], true)
	var soft: RenderingServer.ShadowQuality = [
		RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, RenderingServer.SHADOW_QUALITY_SOFT_LOW,
		RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, RenderingServer.SHADOW_QUALITY_SOFT_HIGH][q]
	RenderingServer.directional_soft_shadow_filter_set_quality(soft)
	RenderingServer.positional_soft_shadow_filter_set_quality(soft)
	var ao: RenderingServer.EnvironmentSSAOQuality = [
		RenderingServer.ENV_SSAO_QUALITY_VERY_LOW, RenderingServer.ENV_SSAO_QUALITY_LOW,
		RenderingServer.ENV_SSAO_QUALITY_MEDIUM, RenderingServer.ENV_SSAO_QUALITY_HIGH][q]
	RenderingServer.environment_set_ssao_quality(ao, q < 3, 0.5, 2, 50.0, 300.0)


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
